// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

//! AI 双语字幕翻译结果 SQLite 持久化缓存（ENR-06）。

use crate::db::{DbResultExt, Library};
use fira_types::{now_ms, FiraError, Result};
use rusqlite::{params, OptionalExtension, Row};
use serde::{Deserialize, Serialize};

/// 缓存的一条字幕翻译结果记录。
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct CachedSubtitleTranslation {
    /// 源字幕内容哈希（如 SHA-256 十六进制）。
    pub source_hash: String,
    /// 目标语言代码（如 `zh-Hans`、`zh-Hant`、`en`、`ja`）。
    pub target_lang: String,
    /// 翻译提供方标识（如 `hymt`、`openai:gpt-4o-mini`、`ollama:qwen2.5`）。
    pub provider: String,
    /// 翻译后的完整双语字幕文本（SRT / ASS / VTT）。
    pub content: String,
    /// 写入或最近刷新时间戳（Unix 毫秒）。
    pub created_at: i64,
}

fn map_cache_row(row: &Row<'_>) -> rusqlite::Result<CachedSubtitleTranslation> {
    Ok(CachedSubtitleTranslation {
        source_hash: row.get(0)?,
        target_lang: row.get(1)?,
        provider: row.get(2)?,
        content: row.get(3)?,
        created_at: row.get(4)?,
    })
}

impl Library {
    /// 查询字幕翻译缓存。
    ///
    /// - 当 `provider` 为 `Some(p)` 时按 `(source_hash, target_lang, provider)` 精确命中；
    /// - 当 `provider` 为 `None` 时返回该 `(source_hash, target_lang)` 下最新写入的缓存。
    pub async fn get_cached_subtitle_translation(
        &self,
        source_hash: &str,
        target_lang: &str,
        provider: Option<&str>,
    ) -> Result<Option<CachedSubtitleTranslation>> {
        let hash = source_hash.to_string();
        let lang = target_lang.to_string();
        let prov = provider.map(str::to_string);
        self.read(move |conn| match prov {
            Some(p) => conn
                .query_row(
                    "SELECT source_hash, target_lang, provider, content, created_at
                     FROM subtitle_translation_cache
                     WHERE source_hash = ?1 AND target_lang = ?2 AND provider = ?3",
                    params![hash, lang, p],
                    map_cache_row,
                )
                .optional()
                .db(),
            None => conn
                .query_row(
                    "SELECT source_hash, target_lang, provider, content, created_at
                     FROM subtitle_translation_cache
                     WHERE source_hash = ?1 AND target_lang = ?2
                     ORDER BY created_at DESC
                     LIMIT 1",
                    params![hash, lang],
                    map_cache_row,
                )
                .optional()
                .db(),
        })
        .await
    }

    /// 写入或覆盖一条字幕翻译缓存（主键为 `(source_hash, target_lang, provider)`）。
    pub async fn put_cached_subtitle_translation(
        &self,
        source_hash: &str,
        target_lang: &str,
        provider: &str,
        content: &str,
    ) -> Result<CachedSubtitleTranslation> {
        let hash = source_hash.trim().to_string();
        let lang = target_lang.trim().to_string();
        let prov = provider.trim().to_string();
        if hash.is_empty() || lang.is_empty() || prov.is_empty() {
            return Err(FiraError::invalid(
                "put_cached_subtitle_translation requires non-empty source_hash, target_lang, and provider",
            ));
        }
        let body = content.to_string();
        let created_at = now_ms();
        self.write(move |conn| {
            conn.execute(
                "INSERT INTO subtitle_translation_cache (
                    source_hash, target_lang, provider, content, created_at
                 ) VALUES (?1, ?2, ?3, ?4, ?5)
                 ON CONFLICT(source_hash, target_lang, provider) DO UPDATE SET
                    content = excluded.content,
                    created_at = excluded.created_at",
                params![hash, lang, prov, body, created_at],
            )
            .db()?;
            Ok(CachedSubtitleTranslation {
                source_hash: hash,
                target_lang: lang,
                provider: prov,
                content: body,
                created_at,
            })
        })
        .await
    }

    /// 按 TTL（`max_age_ms`）与最大保留条数（`max_entries`，按最旧优先淘汰）清理翻译缓存，返回删除条数。
    pub async fn prune_subtitle_translation_cache(
        &self,
        max_entries: Option<usize>,
        max_age_ms: Option<i64>,
    ) -> Result<u64> {
        let now = now_ms();
        self.write(move |conn| {
            let tx = conn.transaction().db()?;
            let mut removed: u64 = 0;

            if let Some(ttl_ms) = max_age_ms {
                let cutoff = now.saturating_sub(ttl_ms.max(0));
                let n = tx
                    .execute(
                        "DELETE FROM subtitle_translation_cache WHERE created_at < ?1",
                        params![cutoff],
                    )
                    .db()?;
                removed += n as u64;
            }

            if let Some(limit) = max_entries {
                let n = if limit == 0 {
                    tx.execute("DELETE FROM subtitle_translation_cache", [])
                        .db()?
                } else {
                    tx.execute(
                        "DELETE FROM subtitle_translation_cache
                         WHERE rowid NOT IN (
                             SELECT rowid
                             FROM subtitle_translation_cache
                             ORDER BY created_at DESC, rowid DESC
                             LIMIT ?1
                         )",
                        params![limit as i64],
                    )
                    .db()?
                };
                removed += n as u64;
            }

            tx.commit().db()?;
            Ok(removed)
        })
        .await
    }

    /// 统计当前字幕翻译缓存总条目数。
    pub async fn count_cached_subtitle_translations(&self) -> Result<u64> {
        self.read(|conn| {
            let count: i64 = conn
                .query_row("SELECT COUNT(*) FROM subtitle_translation_cache", [], |r| {
                    r.get(0)
                })
                .db()?;
            Ok(count.max(0) as u64)
        })
        .await
    }
}

#[cfg(test)]
#[allow(clippy::expect_used, clippy::unwrap_used)]
mod tests {
    use super::*;
    use std::sync::atomic::{AtomicU64, Ordering};

    fn temp_db(tag: &str) -> std::path::PathBuf {
        static COUNTER: AtomicU64 = AtomicU64::new(0);
        let n = COUNTER.fetch_add(1, Ordering::Relaxed);
        let path = std::env::temp_dir().join(format!(
            "fira_sub_cache_{tag}_{}_{n}.sqlite",
            std::process::id()
        ));
        let _ = std::fs::remove_file(&path);
        path
    }

    #[tokio::test]
    async fn subtitle_cache_supports_multi_provider_pk_and_upsert() {
        let db_path = temp_db("pk");
        let lib = Library::open(&db_path).expect("open db");

        lib.put_cached_subtitle_translation(
            "sha256:abc",
            "zh-Hans",
            "hymt",
            "1\n00:00:01,000 --> 00:00:03,000\n你好\nHello\n",
        )
        .await
        .expect("put hymt");
        lib.put_cached_subtitle_translation(
            "sha256:abc",
            "zh-Hans",
            "openai",
            "1\n00:00:01,000 --> 00:00:03,000\n您好\nHello\n",
        )
        .await
        .expect("put openai");

        assert_eq!(
            lib.count_cached_subtitle_translations()
                .await
                .expect("count"),
            2
        );

        let hymt = lib
            .get_cached_subtitle_translation("sha256:abc", "zh-Hans", Some("hymt"))
            .await
            .expect("get hymt")
            .expect("hymt exists");
        assert!(hymt.content.contains("你好"));

        let openai = lib
            .get_cached_subtitle_translation("sha256:abc", "zh-Hans", Some("openai"))
            .await
            .expect("get openai")
            .expect("openai exists");
        assert!(openai.content.contains("您好"));

        // 覆盖更新
        lib.put_cached_subtitle_translation("sha256:abc", "zh-Hans", "hymt", "updated")
            .await
            .expect("update hymt");
        let updated = lib
            .get_cached_subtitle_translation("sha256:abc", "zh-Hans", Some("hymt"))
            .await
            .expect("get updated")
            .expect("exists");
        assert_eq!(updated.content, "updated");

        // 不指定 provider 返回任意最新命中
        let any = lib
            .get_cached_subtitle_translation("sha256:abc", "zh-Hans", None)
            .await
            .expect("get any")
            .expect("exists");
        assert_eq!(any.source_hash, "sha256:abc");

        let _ = std::fs::remove_file(&db_path);
    }

    #[tokio::test]
    async fn subtitle_cache_prunes_by_ttl_and_max_entries() {
        let db_path = temp_db("prune");
        let lib = Library::open(&db_path).expect("open db");

        let now = now_ms();
        // 手动写入带明确时间戳的记录以稳定测试 TTL 与 LRU 淘汰
        lib.write(move |conn| {
            let entries = [
                ("h1", "zh-Hans", "hymt", "very-old", now - 10_000_000),
                ("h2", "zh-Hans", "hymt", "old", now - 500),
                ("h3", "zh-Hans", "hymt", "mid", now - 200),
                ("h4", "zh-Hans", "hymt", "newest", now - 50),
            ];
            for (h, l, p, c, ts) in entries {
                conn.execute(
                    "INSERT INTO subtitle_translation_cache (source_hash, target_lang, provider, content, created_at)
                     VALUES (?1, ?2, ?3, ?4, ?5)",
                    params![h, l, p, c, ts],
                )
                .db()?;
            }
            Ok(())
        })
        .await
        .expect("seed");

        // 先按 TTL=60s 清理掉 h1，再限制最多保留 2 条清理掉 h2
        let pruned = lib
            .prune_subtitle_translation_cache(Some(2), Some(60_000))
            .await
            .expect("prune");
        assert_eq!(pruned, 2);
        assert_eq!(
            lib.count_cached_subtitle_translations()
                .await
                .expect("count"),
            2
        );
        assert!(lib
            .get_cached_subtitle_translation("h1", "zh-Hans", Some("hymt"))
            .await
            .expect("q1")
            .is_none());
        assert!(lib
            .get_cached_subtitle_translation("h2", "zh-Hans", Some("hymt"))
            .await
            .expect("q2")
            .is_none());
        assert!(lib
            .get_cached_subtitle_translation("h3", "zh-Hans", Some("hymt"))
            .await
            .expect("q3")
            .is_some());
        assert!(lib
            .get_cached_subtitle_translation("h4", "zh-Hans", Some("hymt"))
            .await
            .expect("q4")
            .is_some());

        let _ = std::fs::remove_file(&db_path);
    }
}
