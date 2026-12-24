// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

//! 持久化轮转文件日志器（`<data_dir>/logs/fira-core.log`，最多 2 个文件 × 2 MiB）。
//!
//! 纯标准库 + `tracing` 实现，零额外 crate 依赖：
//! - 仅记录 `fira_*` 核心模块的 `INFO` / `WARN` / `ERROR` 诊断日志；
//! - 通过有界非阻塞通道 (`SyncSender`, 1024 行) 交给后台独立线程顺序写盘，
//!   绝不阻塞 Tokio 运行时或 Flutter UI；
//! - 单文件达到 2 MiB 时原子轮转为 `fira-core.1.log`，硬上限 4 MiB。

use std::fmt::{self, Write as _};
use std::fs::{File, OpenOptions};
use std::io::Write;
use std::path::{Path, PathBuf};
use std::sync::mpsc::{self, SyncSender};
use std::sync::OnceLock;
use std::time::{SystemTime, UNIX_EPOCH};
use tracing::field::{Field, Visit};
use tracing::span::{Attributes, Id, Record};
use tracing::{Event, Level, Metadata, Subscriber};

/// 单份日志文件最大字节数（2 MiB）。
pub const MAX_LOG_FILE_BYTES: u64 = 2 * 1024 * 1024;
/// 后台日志通道容量（满时丢弃而非阻塞调用线程）。
const LOG_CHANNEL_CAP: usize = 1024;
/// 主日志文件名。
pub const CORE_LOG_FILE_NAME: &str = "fira-core.log";
/// 轮转归档文件名。
pub const CORE_LOG_BACKUP_NAME: &str = "fira-core.1.log";

static LOG_DIR: OnceLock<PathBuf> = OnceLock::new();

/// 返回已初始化的日志目录路径（`<data_dir>/logs`）。
pub fn current_log_dir() -> Option<PathBuf> {
    LOG_DIR.get().cloned()
}

/// 初始化持久化轮转文件日志器（幂等；若全局 `tracing` 订阅者已存在则静默保留现有订阅者）。
pub fn init_file_logger(data_dir: &Path) -> PathBuf {
    if let Some(existing) = LOG_DIR.get() {
        return existing.clone();
    }
    let log_dir = data_dir.join("logs");
    let _ = std::fs::create_dir_all(&log_dir);
    let _ = LOG_DIR.set(log_dir.clone());

    let subscriber = RotatingFileSubscriber::spawn(log_dir.clone(), MAX_LOG_FILE_BYTES);
    let _ = tracing::subscriber::set_global_default(subscriber);
    log_dir
}

struct RotatingFileSubscriber {
    tx: SyncSender<String>,
}

impl RotatingFileSubscriber {
    fn spawn(log_dir: PathBuf, max_bytes: u64) -> Self {
        let (tx, rx) = mpsc::sync_channel::<String>(LOG_CHANNEL_CAP);
        let _ = std::thread::Builder::new()
            .name("fira-file-logger".to_string())
            .spawn(move || {
                let mut writer = RotatingWriter::open(log_dir, max_bytes);
                for line in rx {
                    writer.write_line(&line);
                }
            });
        Self { tx }
    }
}

impl Subscriber for RotatingFileSubscriber {
    fn enabled(&self, metadata: &Metadata<'_>) -> bool {
        if *metadata.level() > Level::INFO {
            return false;
        }
        let target = metadata.target();
        target.starts_with("fira_")
            || target.starts_with("vfs::")
            || target == "fira"
            || *metadata.level() <= Level::WARN
    }

    fn new_span(&self, _span: &Attributes<'_>) -> Id {
        Id::from_u64(1)
    }

    fn record(&self, _span: &Id, _values: &Record<'_>) {}

    fn record_follows_from(&self, _span: &Id, _follows: &Id) {}

    fn event(&self, event: &Event<'_>) {
        let meta = event.metadata();
        if !self.enabled(meta) {
            return;
        }
        let mut visitor = LineVisitor::default();
        event.record(&mut visitor);

        let ts = format_utc_millis();
        let level = meta.level().as_str();
        let target = meta.target();
        let line = if visitor.fields.is_empty() {
            format!("{ts} {level:<5} {target}: {}\n", visitor.message)
        } else if visitor.message.is_empty() {
            format!("{ts} {level:<5} {target}: {}\n", visitor.fields)
        } else {
            format!(
                "{ts} {level:<5} {target}: {} | {}\n",
                visitor.message, visitor.fields
            )
        };
        let _ = self.tx.try_send(line);
    }

    fn enter(&self, _span: &Id) {}

    fn exit(&self, _span: &Id) {}
}

#[derive(Default)]
struct LineVisitor {
    message: String,
    fields: String,
}

impl Visit for LineVisitor {
    fn record_debug(&mut self, field: &Field, value: &dyn fmt::Debug) {
        if field.name() == "message" {
            let _ = write!(self.message, "{value:?}");
        } else {
            if !self.fields.is_empty() {
                self.fields.push(' ');
            }
            let _ = write!(self.fields, "{}={value:?}", field.name());
        }
    }

    fn record_str(&mut self, field: &Field, value: &str) {
        if field.name() == "message" {
            self.message.push_str(value);
        } else {
            if !self.fields.is_empty() {
                self.fields.push(' ');
            }
            let _ = write!(self.fields, "{}={value}", field.name());
        }
    }
}

struct RotatingWriter {
    log_dir: PathBuf,
    max_bytes: u64,
    file: Option<File>,
    written: u64,
}

impl RotatingWriter {
    fn open(log_dir: PathBuf, max_bytes: u64) -> Self {
        let _ = std::fs::create_dir_all(&log_dir);
        let active = log_dir.join(CORE_LOG_FILE_NAME);
        let existing_len = std::fs::metadata(&active).map(|m| m.len()).unwrap_or(0);
        let file = OpenOptions::new()
            .create(true)
            .append(true)
            .open(&active)
            .ok();
        Self {
            log_dir,
            max_bytes: max_bytes.max(1024),
            file,
            written: existing_len,
        }
    }

    fn write_line(&mut self, line: &str) {
        let bytes = line.as_bytes();
        if self.written.saturating_add(bytes.len() as u64) > self.max_bytes {
            self.rotate();
        }
        if let Some(ref mut f) = self.file {
            if f.write_all(bytes).is_ok() {
                let _ = f.flush();
                self.written = self.written.saturating_add(bytes.len() as u64);
            }
        }
    }

    fn rotate(&mut self) {
        self.file = None;
        let active = self.log_dir.join(CORE_LOG_FILE_NAME);
        let backup = self.log_dir.join(CORE_LOG_BACKUP_NAME);
        let _ = std::fs::remove_file(&backup);
        let _ = std::fs::rename(&active, &backup);
        self.file = OpenOptions::new()
            .create(true)
            .write(true)
            .truncate(true)
            .open(&active)
            .ok();
        self.written = 0;
    }
}

fn format_utc_millis() -> String {
    let dur = SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .unwrap_or_default();
    let total_secs = dur.as_secs();
    let millis = dur.subsec_millis();
    let days = total_secs / 86_400;
    let sod = total_secs % 86_400;
    let hour = sod / 3_600;
    let min = (sod % 3_600) / 60;
    let sec = sod % 60;
    let (year, month, day) = civil_from_days(days as i64);
    format!("{year:04}-{month:02}-{day:02}T{hour:02}:{min:02}:{sec:02}.{millis:03}Z")
}

/// Howard Hinnant 算法：将自 1970-01-01 起的 UTC 天数转换为公历 `(year, month, day)`。
fn civil_from_days(days_since_epoch: i64) -> (i64, u32, u32) {
    let z = days_since_epoch + 719_468;
    let era = if z >= 0 { z } else { z - 146_096 } / 146_097;
    let doe = (z - era * 146_097) as u64;
    let yoe = (doe - doe / 1460 + doe / 36_524 - doe / 146_096) / 365;
    let y = yoe as i64 + era * 400;
    let doy = doe - (365 * yoe + yoe / 4 - yoe / 100);
    let mp = (5 * doy + 2) / 153;
    let d = doy - (153 * mp + 2) / 5 + 1;
    let m = if mp < 10 { mp + 3 } else { mp - 9 };
    let year = if m <= 2 { y + 1 } else { y };
    (year, m as u32, d as u32)
}

#[cfg(test)]
#[allow(clippy::unwrap_used, clippy::expect_used)]
mod tests {
    use super::*;

    #[test]
    fn rotating_writer_caps_to_two_files_and_formats_utc_lines() {
        let dir = std::env::temp_dir().join(format!(
            "fira_logger_rotate_{}_{}",
            std::process::id(),
            fira_types::now_ms()
        ));
        let _ = std::fs::remove_dir_all(&dir);
        let mut writer = RotatingWriter::open(dir.clone(), 1024);

        let payload = "2026-12-24T00:00:00.000Z INFO  fira_core: test log line 0123456789abcdef\n";
        for _ in 0..30 {
            writer.write_line(payload);
        }
        drop(writer);

        let active = dir.join(CORE_LOG_FILE_NAME);
        let backup = dir.join(CORE_LOG_BACKUP_NAME);
        assert!(active.is_file());
        assert!(backup.is_file());
        assert!(std::fs::metadata(&active).unwrap().len() <= 1024);
        assert!(std::fs::metadata(&backup).unwrap().len() <= 1024);
        assert!(format_utc_millis().ends_with('Z'));

        let _ = std::fs::remove_dir_all(&dir);
    }
}
