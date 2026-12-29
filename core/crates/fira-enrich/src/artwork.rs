// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

//! 本地 WebP 海报与横幅剧照缓存。
//!
//! 缓存目录布局：
//! - `<cache_root>/posters/<sha256>.webp`（宽度上限 600px，等比缩放，不放大原图）
//! - `<cache_root>/backdrops/<sha256>.webp`（宽度上限 1280px，等比缩放，不放大原图）
//!
//! 所有落盘均采用同目录 `*.fira-tmp` 写入后原子重命名，避免异常退出留下半截文件。

use fira_types::{ErrorCode, FiraError, Result};
use sha2::{Digest, Sha256};
use std::io::Cursor;
use std::path::{Path, PathBuf};
use std::sync::atomic::{AtomicU64, Ordering};
use std::time::Duration;

/// 单张远端图片允许下载的最大字节数（16 MiB）。
pub const MAX_IMAGE_BYTES: usize = 16 * 1024 * 1024;

/// 海报最大宽度（像素）。
pub const POSTER_MAX_WIDTH: u32 = 600;

/// 横幅剧照最大宽度（像素）。
pub const BACKDROP_MAX_WIDTH: u32 = 1280;

/// 横版封面右侧竖版裁剪默认宽度占比（47.2%，例如 800×538 -> 378×538 ≈ 2:3 竖版海报）。
pub const DEFAULT_RIGHT_CROP_RATIO: f32 = 0.472;

/// 触发右侧竖版裁剪的最低横纵比阈值（低于该值说明原图已接近竖版，直接完整保留）。
pub const LANDSCAPE_CROP_MIN_ASPECT: f32 = 1.35;

/// 缩略图缩放滤波算法（Triangle 兼具清晰度与批处理速度）。
const RESIZE_FILTER: image::imageops::FilterType = image::imageops::FilterType::Triangle;

static TMP_SEQ: AtomicU64 = AtomicU64::new(1);

/// 艺术图类型（决定子目录与最大宽度）。
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash)]
pub enum ArtworkKind {
    /// 竖版海报（最大宽度 600px）。
    Poster,
    /// 横版背景剧照（最大宽度 1280px）。
    Backdrop,
}

impl ArtworkKind {
    /// 缓存子目录名。
    pub const fn subdir(self) -> &'static str {
        match self {
            Self::Poster => "posters",
            Self::Backdrop => "backdrops",
        }
    }

    /// 该类型允许的最大输出宽度（像素）。
    pub const fn max_width(self) -> u32 {
        match self {
            Self::Poster => POSTER_MAX_WIDTH,
            Self::Backdrop => BACKDROP_MAX_WIDTH,
        }
    }
}

/// 本地 WebP 海报 / 剧照缓存管理器。
#[derive(Debug, Clone)]
pub struct ArtworkCache {
    root: PathBuf,
    client: reqwest::Client,
}

impl ArtworkCache {
    /// 使用默认 HTTP 客户端创建本地缓存句柄。
    pub fn new(cache_root: impl Into<PathBuf>) -> Result<Self> {
        let client = reqwest::Client::builder()
            .user_agent(crate::bangumi::BANGUMI_USER_AGENT)
            .timeout(Duration::from_secs(15))
            .connect_timeout(Duration::from_secs(5))
            .pool_max_idle_per_host(4)
            .build()
            .map_err(|e| {
                FiraError::internal(format!("failed to build artwork HTTP client: {e}"))
            })?;
        Ok(Self::with_client(cache_root, client))
    }

    /// 使用指定的 `reqwest::Client` 创建本地缓存句柄。
    pub fn with_client(cache_root: impl Into<PathBuf>, client: reqwest::Client) -> Self {
        Self {
            root: cache_root.into(),
            client,
        }
    }

    /// 缓存根目录。
    pub fn root(&self) -> &Path {
        &self.root
    }

    /// 按规范化 URL 的 SHA-256 计算本地缓存路径。
    pub fn path_for_url(&self, kind: ArtworkKind, url: &str) -> PathBuf {
        let normalized = url.trim();
        let hash = sha256_hex(normalized.as_bytes());
        self.root.join(kind.subdir()).join(format!("{hash}.webp"))
    }

    /// 按图片原始字节的 SHA-256 计算本地缓存路径。
    pub fn path_for_bytes(&self, kind: ArtworkKind, raw_bytes: &[u8]) -> PathBuf {
        let hash = sha256_hex(raw_bytes);
        self.root.join(kind.subdir()).join(format!("{hash}.webp"))
    }

    /// 按 URL 与右侧裁剪比例计算本地竖版海报缓存路径（`posters/rc472_<sha256>.webp`）。
    pub fn path_for_right_crop_url(&self, url: &str, width_ratio: f32) -> PathBuf {
        let ratio_milli = (sanitize_crop_ratio(width_ratio) * 1000.0).round() as u32;
        let hash = sha256_hex(url.trim().as_bytes());
        self.root
            .join(ArtworkKind::Poster.subdir())
            .join(format!("rc{ratio_milli}_{hash}.webp"))
    }

    /// 按原始字节与右侧裁剪比例计算本地竖版海报缓存路径（`posters/rc472_<sha256>.webp`）。
    pub fn path_for_right_crop_bytes(&self, raw_bytes: &[u8], width_ratio: f32) -> PathBuf {
        let ratio_milli = (sanitize_crop_ratio(width_ratio) * 1000.0).round() as u32;
        let hash = sha256_hex(raw_bytes);
        self.root
            .join(ArtworkKind::Poster.subdir())
            .join(format!("rc{ratio_milli}_{hash}.webp"))
    }

    /// 下载远端横版封面，按右侧 `width_ratio`（默认 `0.472`）裁剪为 2:3 竖版海报并写入 WebP 缓存。
    ///
    /// 若图片原本已为竖版（`width / height < 1.35`），则不做裁剪直接作为标准海报缓存。
    pub async fn fetch_and_cache_right_crop(&self, url: &str, width_ratio: f32) -> Result<PathBuf> {
        let ratio = sanitize_crop_ratio(width_ratio);
        let target = self.path_for_right_crop_url(url, ratio);
        if is_non_empty_file(&target) {
            return Ok(target);
        }
        let raw_bytes = self.download_bytes(url).await?;
        self.encode_right_crop_and_write_atomic(target, ratio, raw_bytes)
            .await
    }

    /// 对本地已读取的横版封面字节执行右侧 `width_ratio` 裁剪并写入 WebP 海报缓存。
    pub async fn store_right_crop_bytes(
        &self,
        raw_bytes: Vec<u8>,
        width_ratio: f32,
    ) -> Result<PathBuf> {
        if raw_bytes.is_empty() {
            return Err(FiraError::invalid("artwork bytes are empty"));
        }
        let ratio = sanitize_crop_ratio(width_ratio);
        let target = self.path_for_right_crop_bytes(&raw_bytes, ratio);
        if is_non_empty_file(&target) {
            return Ok(target);
        }
        self.encode_right_crop_and_write_atomic(target, ratio, raw_bytes)
            .await
    }

    /// 下载远端图片、等比缩放并编码为 WebP 写入缓存。
    ///
    /// 若相同 URL 的缓存文件已存在且非空，直接命中去重返回，不再发起网络请求或重复落盘。
    pub async fn fetch_and_cache(&self, kind: ArtworkKind, url: &str) -> Result<PathBuf> {
        let target = self.path_for_url(kind, url);
        if is_non_empty_file(&target) {
            return Ok(target);
        }

        let raw_bytes = self.download_bytes(url).await?;
        self.encode_and_write_atomic(target, kind.max_width(), raw_bytes)
            .await
    }

    /// 将已获取的原始图片字节转码为 WebP 并按内容 SHA-256 去重写入缓存。
    pub async fn store_bytes(&self, kind: ArtworkKind, raw_bytes: Vec<u8>) -> Result<PathBuf> {
        if raw_bytes.is_empty() {
            return Err(FiraError::invalid("artwork bytes are empty"));
        }
        let target = self.path_for_bytes(kind, &raw_bytes);
        if is_non_empty_file(&target) {
            return Ok(target);
        }
        self.encode_and_write_atomic(target, kind.max_width(), raw_bytes)
            .await
    }

    async fn download_bytes(&self, url: &str) -> Result<Vec<u8>> {
        let parsed = url::Url::parse(url.trim())
            .map_err(|e| FiraError::invalid(format!("invalid artwork URL: {e}")))?;
        if !matches!(parsed.scheme(), "http" | "https") {
            return Err(FiraError::invalid(
                "artwork URL must use http or https scheme",
            ));
        }
        let mut resp = self.client.get(parsed).send().await.map_err(|e| {
            FiraError::new(
                ErrorCode::Network,
                format!("artwork fetch failed: {}", e.without_url()),
            )
        })?;

        let status = resp.status();
        if !status.is_success() {
            let code = match status.as_u16() {
                404 => ErrorCode::NotFound,
                429 | 503 => ErrorCode::RateLimited,
                401 => ErrorCode::Auth,
                _ => ErrorCode::Network,
            };
            return Err(FiraError::new(
                code,
                format!("artwork download returned HTTP {}", status.as_u16()),
            ));
        }

        let declared_len = resp.content_length();
        if let Some(len) = declared_len {
            if len > MAX_IMAGE_BYTES as u64 {
                return Err(FiraError::invalid(format!(
                    "artwork exceeds size limit ({len} > {MAX_IMAGE_BYTES})"
                )));
            }
        }

        if let Some(content_type) = resp
            .headers()
            .get(reqwest::header::CONTENT_TYPE)
            .and_then(|v| v.to_str().ok())
        {
            let lower = content_type.to_ascii_lowercase();
            if !lower.starts_with("image/") && !lower.starts_with("application/octet-stream") {
                return Err(FiraError::unsupported(format!(
                    "unexpected artwork content-type: {content_type}"
                )));
            }
        }

        let initial_cap = declared_len
            .and_then(|n| usize::try_from(n).ok())
            .unwrap_or(0)
            .min(256 * 1024);
        let mut bytes = Vec::with_capacity(initial_cap);
        while let Some(chunk) = resp.chunk().await.map_err(|e| {
            FiraError::new(
                ErrorCode::Network,
                format!("artwork body read failed: {}", e.without_url()),
            )
        })? {
            if bytes.len().saturating_add(chunk.len()) > MAX_IMAGE_BYTES {
                return Err(FiraError::invalid(format!(
                    "artwork exceeds size limit (> {MAX_IMAGE_BYTES})"
                )));
            }
            bytes.extend_from_slice(&chunk);
        }

        if bytes.is_empty() {
            return Err(FiraError::new(
                ErrorCode::Decode,
                "artwork response body is empty",
            ));
        }
        Ok(bytes)
    }

    async fn encode_and_write_atomic(
        &self,
        target: PathBuf,
        max_width: u32,
        raw_bytes: Vec<u8>,
    ) -> Result<PathBuf> {
        tokio::task::spawn_blocking(move || {
            let webp = transcode_to_webp(&raw_bytes, max_width)?;
            atomic_write(&target, &webp)?;
            Ok(target)
        })
        .await
        .map_err(|e| FiraError::internal(format!("artwork transcode task failed: {e}")))?
    }

    async fn encode_right_crop_and_write_atomic(
        &self,
        target: PathBuf,
        width_ratio: f32,
        raw_bytes: Vec<u8>,
    ) -> Result<PathBuf> {
        tokio::task::spawn_blocking(move || {
            let webp = crop_right_half_to_webp(&raw_bytes, width_ratio, POSTER_MAX_WIDTH)?;
            atomic_write(&target, &webp)?;
            Ok(target)
        })
        .await
        .map_err(|e| FiraError::internal(format!("artwork right-crop task failed: {e}")))?
    }
}

fn sanitize_crop_ratio(width_ratio: f32) -> f32 {
    if width_ratio.is_finite() && (0.2..=1.0).contains(&width_ratio) {
        width_ratio
    } else {
        DEFAULT_RIGHT_CROP_RATIO
    }
}

/// 解码图片并对横版封面（`w / h >= 1.35`）执行右侧 `width_ratio`（默认 47.2%）裁剪，
/// 再按 `max_width` 等比缩放并编码为无损 WebP 字节流。
///
/// 若原图已为竖版（`w / h < 1.35`），保持完整画面不裁剪。
pub fn crop_right_half_to_webp(
    raw_bytes: &[u8],
    width_ratio: f32,
    max_width: u32,
) -> Result<Vec<u8>> {
    if raw_bytes.is_empty() {
        return Err(FiraError::invalid("empty image buffer"));
    }
    let ratio = sanitize_crop_ratio(width_ratio);
    let mut reader = image::ImageReader::new(Cursor::new(raw_bytes))
        .with_guessed_format()
        .map_err(|e| {
            FiraError::new(
                ErrorCode::Decode,
                format!("unable to detect image format: {e}"),
            )
        })?;
    let mut limits = image::Limits::default();
    limits.max_image_width = Some(8192);
    limits.max_image_height = Some(8192);
    limits.max_alloc = Some(128 * 1024 * 1024);
    reader.limits(limits);

    let decoded = reader
        .decode()
        .map_err(|e| FiraError::new(ErrorCode::Decode, format!("image decode failed: {e}")))?;

    let (src_w, src_h) = (decoded.width(), decoded.height());
    if src_w == 0 || src_h == 0 {
        return Err(FiraError::new(
            ErrorCode::Decode,
            "decoded image has zero dimensions",
        ));
    }

    let aspect = src_w as f32 / src_h as f32;
    let working = if aspect >= LANDSCAPE_CROP_MIN_ASPECT {
        let crop_w = ((src_w as f32) * ratio).round().clamp(1.0, src_w as f32) as u32;
        let x = src_w.saturating_sub(crop_w);
        let view = image::imageops::crop_imm(&decoded, x, 0, crop_w, src_h);
        image::DynamicImage::ImageRgba8(view.to_image())
    } else {
        decoded
    };

    let (cur_w, cur_h) = (working.width(), working.height());
    let resized = if max_width > 0 && cur_w > max_width {
        let scale = f64::from(max_width) / f64::from(cur_w);
        let new_h = ((f64::from(cur_h) * scale).round() as u32).max(1);
        working.resize_exact(max_width, new_h, RESIZE_FILTER)
    } else {
        working
    };

    let (w, h) = (resized.width(), resized.height());
    let rgb = resized.to_rgb8();
    let mut out = Vec::with_capacity(32 * 1024);
    image::codecs::webp::WebPEncoder::new_lossless(&mut out)
        .encode(rgb.as_raw(), w, h, image::ExtendedColorType::Rgb8)
        .map_err(|e| FiraError::internal(format!("WebP encode failed: {e}")))?;

    Ok(out)
}

/// 解码原始图片字节、按最大宽度等比缩小（不放大），并编码为 WebP 字节流。
pub fn transcode_to_webp(raw_bytes: &[u8], max_width: u32) -> Result<Vec<u8>> {
    if raw_bytes.is_empty() {
        return Err(FiraError::invalid("empty image buffer"));
    }
    let mut reader = image::ImageReader::new(Cursor::new(raw_bytes))
        .with_guessed_format()
        .map_err(|e| {
            FiraError::new(
                ErrorCode::Decode,
                format!("unable to detect image format: {e}"),
            )
        })?;
    let mut limits = image::Limits::default();
    limits.max_image_width = Some(8192);
    limits.max_image_height = Some(8192);
    limits.max_alloc = Some(128 * 1024 * 1024);
    reader.limits(limits);

    let decoded = reader
        .decode()
        .map_err(|e| FiraError::new(ErrorCode::Decode, format!("image decode failed: {e}")))?;

    let (src_w, src_h) = (decoded.width(), decoded.height());
    if src_w == 0 || src_h == 0 {
        return Err(FiraError::new(
            ErrorCode::Decode,
            "decoded image has zero dimensions",
        ));
    }

    let resized = if max_width > 0 && src_w > max_width {
        let ratio = f64::from(max_width) / f64::from(src_w);
        let new_h = ((f64::from(src_h) * ratio).round() as u32).max(1);
        decoded.resize_exact(max_width, new_h, RESIZE_FILTER)
    } else {
        decoded
    };

    let (w, h) = (resized.width(), resized.height());
    let rgb = resized.to_rgb8();
    let mut out = Vec::with_capacity(32 * 1024);
    image::codecs::webp::WebPEncoder::new_lossless(&mut out)
        .encode(rgb.as_raw(), w, h, image::ExtendedColorType::Rgb8)
        .map_err(|e| FiraError::internal(format!("WebP encode failed: {e}")))?;

    Ok(out)
}

/// 计算字节切片的小写 SHA-256 十六进制摘要。
pub fn sha256_hex(data: &[u8]) -> String {
    let mut hasher = Sha256::new();
    hasher.update(data);
    hex::encode(hasher.finalize())
}

fn is_non_empty_file(path: &Path) -> bool {
    std::fs::metadata(path).is_ok_and(|m| m.is_file() && m.len() > 0)
}

fn atomic_write(target: &Path, bytes: &[u8]) -> Result<()> {
    if let Some(parent) = target.parent() {
        std::fs::create_dir_all(parent)?;
    }
    let seq = TMP_SEQ.fetch_add(1, Ordering::Relaxed);
    let tmp_name = format!(
        "{}.{}.{}.fira-tmp",
        target
            .file_name()
            .and_then(|n| n.to_str())
            .unwrap_or("artwork"),
        std::process::id(),
        seq
    );
    let tmp_path = target.with_file_name(tmp_name);
    std::fs::write(&tmp_path, bytes)?;
    match std::fs::rename(&tmp_path, target) {
        Ok(()) => Ok(()),
        Err(err) => {
            // 并发写入同路径在 Windows 上可能遇到 AlreadyExists，若目标已完整存在则清理临时文件并成功返回。
            if is_non_empty_file(target) {
                let _ = std::fs::remove_file(&tmp_path);
                Ok(())
            } else {
                let _ = std::fs::remove_file(&tmp_path);
                Err(err.into())
            }
        }
    }
}

#[cfg(test)]
#[allow(clippy::expect_used, clippy::unwrap_used)]
mod tests {
    use super::*;

    fn sample_png(width: u32, height: u32) -> Vec<u8> {
        let img = image::RgbImage::from_fn(width, height, |x, y| {
            image::Rgb([(x % 256) as u8, (y % 256) as u8, 128])
        });
        let mut buf = Vec::new();
        let dyn_img = image::DynamicImage::ImageRgb8(img);
        dyn_img
            .write_to(&mut Cursor::new(&mut buf), image::ImageFormat::Png)
            .expect("encode png");
        buf
    }

    #[test]
    fn transcodes_and_resizes_poster_maintaining_aspect_ratio() {
        let png = sample_png(1200, 1800);
        let webp = transcode_to_webp(&png, POSTER_MAX_WIDTH).expect("transcode");
        assert!(webp.starts_with(b"RIFF"));
        let decoded = image::load_from_memory(&webp).expect("decode webp");
        assert_eq!(decoded.width(), 600);
        assert_eq!(decoded.height(), 900);
    }

    #[test]
    fn does_not_upscale_smaller_images() {
        let png = sample_png(300, 450);
        let webp = transcode_to_webp(&png, POSTER_MAX_WIDTH).expect("transcode");
        let decoded = image::load_from_memory(&webp).expect("decode webp");
        assert_eq!(decoded.width(), 300);
        assert_eq!(decoded.height(), 450);
    }

    #[test]
    fn right_crop_extracts_47_2_percent_from_landscape_fanart() {
        // Left half red (200, 10, 10), right half blue (10, 40, 220) on an 800x538 canvas.
        let img = image::RgbImage::from_fn(800, 538, |x, _y| {
            if x < 422 {
                image::Rgb([200, 10, 10])
            } else {
                image::Rgb([10, 40, 220])
            }
        });
        let mut png = Vec::new();
        image::DynamicImage::ImageRgb8(img)
            .write_to(&mut Cursor::new(&mut png), image::ImageFormat::Png)
            .expect("encode png");

        let webp = crop_right_half_to_webp(&png, DEFAULT_RIGHT_CROP_RATIO, POSTER_MAX_WIDTH)
            .expect("crop landscape");
        let decoded = image::load_from_memory(&webp).expect("decode cropped webp");
        // 800 * 0.472 = 377.6 -> 378
        assert_eq!(decoded.width(), 378);
        assert_eq!(decoded.height(), 538);
        let px = decoded.to_rgb8().get_pixel(10, 10).0;
        assert_eq!(
            px,
            [10, 40, 220],
            "cropped poster must come from right half"
        );
    }

    #[test]
    fn right_crop_preserves_already_portrait_image() {
        let png = sample_png(400, 600);
        let webp = crop_right_half_to_webp(&png, DEFAULT_RIGHT_CROP_RATIO, POSTER_MAX_WIDTH)
            .expect("portrait pass-through");
        let decoded = image::load_from_memory(&webp).expect("decode webp");
        assert_eq!(decoded.width(), 400);
        assert_eq!(decoded.height(), 600);
    }
}
