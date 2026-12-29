// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

//! 本地艺术图缓存（海报、横幅剧照、透明台标 ClearLogo、分季海报、分集剧照与演职员头像）。
//!
//! 编码策略（兼顾画质、体积与移动端/TV 解码速度）：
//! - 摄影类槽位（[`ArtworkKind::Poster`]、[`ArtworkKind::Backdrop`]、[`ArtworkKind::SeasonPoster`]、
//!   [`ArtworkKind::EpisodeStill`]、[`ArtworkKind::ActorAvatar`]）：高效率有损 JPEG（默认质量 Q84，`.jpg`）；
//! - 透明台标槽位（[`ArtworkKind::ClearLogo`]）：保留 Alpha 通道的无损 RGBA WebP（`.webp`）。
//!
//! 向后兼容：查询任意摄影类槽位缓存时，若新版 `.jpg` 尚未生成但磁盘已存在历史 `.webp` 文件，
//! 将直接复用该 `.webp` 文件避免重复下载。所有落盘均采用同目录 `*.fira-tmp` 原子重命名。

use fira_types::{ErrorCode, FiraError, Result};
use sha2::{Digest, Sha256};
use std::io::Cursor;
use std::path::{Path, PathBuf};
use std::sync::atomic::{AtomicU64, Ordering};
use std::time::Duration;

/// 单张远端图片允许下载的最大字节数（16 MiB）。
pub const MAX_IMAGE_BYTES: usize = 16 * 1024 * 1024;

/// 竖版海报最大宽度（像素）。
pub const POSTER_MAX_WIDTH: u32 = 600;

/// 横幅背景剧照最大宽度（像素）。
pub const BACKDROP_MAX_WIDTH: u32 = 1280;

/// 透明台标 ClearLogo 最大宽度（像素）。
pub const CLEARLOGO_MAX_WIDTH: u32 = 500;

/// 分季竖版海报最大宽度（像素）。
pub const SEASON_POSTER_MAX_WIDTH: u32 = 600;

/// 分集 16:9 剧照最大宽度（像素）。
pub const EPISODE_STILL_MAX_WIDTH: u32 = 780;

/// 演职员头像最大宽度（像素）。
pub const ACTOR_AVATAR_MAX_WIDTH: u32 = 300;

/// 摄影类艺术图默认 JPEG 有损压缩质量（1..=100）。
pub const DEFAULT_JPEG_QUALITY: u8 = 84;

/// 横版封面右侧竖版裁剪默认宽度占比（47.2%，例如 800×538 -> 378×538 ≈ 2:3 竖版海报）。
pub const DEFAULT_RIGHT_CROP_RATIO: f32 = 0.472;

/// 触发右侧竖版裁剪的最低横纵比阈值（低于该值说明原图已接近竖版，直接完整保留）。
pub const LANDSCAPE_CROP_MIN_ASPECT: f32 = 1.35;

/// 缩略图缩放滤波算法（Triangle 兼具清晰度与批处理速度）。
const RESIZE_FILTER: image::imageops::FilterType = image::imageops::FilterType::Triangle;

static TMP_SEQ: AtomicU64 = AtomicU64::new(1);

/// 已缓存艺术图结果（附带真实像素宽高，供客户端按宽高比自适应裁剪）。
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct CachedArtwork {
    /// 本地缓存文件绝对路径。
    pub path: PathBuf,
    /// 缓存图片宽度（像素；若仅命中文件但头信息不可读则为 0）。
    pub width: u32,
    /// 缓存图片高度（像素；若仅命中文件但头信息不可读则为 0）。
    pub height: u32,
}

/// 艺术图类型（决定子目录、最大宽度与编码格式）。
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash)]
pub enum ArtworkKind {
    /// 竖版海报（最大宽度 600px，有损 JPEG Q84）。
    Poster,
    /// 横版背景剧照（最大宽度 1280px，有损 JPEG Q84）。
    Backdrop,
    /// 透明台标 ClearLogo（最大宽度 500px，无损 RGBA WebP）。
    ClearLogo,
    /// 分季竖版海报（最大宽度 600px，有损 JPEG Q84）。
    SeasonPoster,
    /// 分集剧照（最大宽度 780px，有损 JPEG Q84）。
    EpisodeStill,
    /// 演职员头像（最大宽度 300px，有损 JPEG Q84）。
    ActorAvatar,
}

impl ArtworkKind {
    /// 缓存子目录名。
    pub const fn subdir(self) -> &'static str {
        match self {
            Self::Poster => "posters",
            Self::Backdrop => "backdrops",
            Self::ClearLogo => "clearlogos",
            Self::SeasonPoster => "season_posters",
            Self::EpisodeStill => "episode_stills",
            Self::ActorAvatar => "actor_avatars",
        }
    }

    /// 该类型允许的最大输出宽度（像素）。
    pub const fn max_width(self) -> u32 {
        match self {
            Self::Poster => POSTER_MAX_WIDTH,
            Self::Backdrop => BACKDROP_MAX_WIDTH,
            Self::ClearLogo => CLEARLOGO_MAX_WIDTH,
            Self::SeasonPoster => SEASON_POSTER_MAX_WIDTH,
            Self::EpisodeStill => EPISODE_STILL_MAX_WIDTH,
            Self::ActorAvatar => ACTOR_AVATAR_MAX_WIDTH,
        }
    }

    /// 该类型是否需要保留 Alpha 透明通道（仅 ClearLogo 使用无损 RGBA WebP）。
    pub const fn preserves_alpha(self) -> bool {
        matches!(self, Self::ClearLogo)
    }

    /// 新写入缓存文件的扩展名（摄影类为 `"jpg"`，ClearLogo 为 `"webp"`）。
    pub const fn extension(self) -> &'static str {
        if self.preserves_alpha() {
            "webp"
        } else {
            "jpg"
        }
    }
}

/// 本地艺术图缓存管理器。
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
            .pool_max_idle_per_host(8)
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

    /// 按规范化 URL 的 SHA-256 计算规范新缓存路径。
    pub fn path_for_url(&self, kind: ArtworkKind, url: &str) -> PathBuf {
        let normalized = url.trim();
        let hash = sha256_hex(normalized.as_bytes());
        self.root
            .join(kind.subdir())
            .join(format!("{hash}.{}", kind.extension()))
    }

    /// 按图片原始字节的 SHA-256 计算规范新缓存路径。
    pub fn path_for_bytes(&self, kind: ArtworkKind, raw_bytes: &[u8]) -> PathBuf {
        let hash = sha256_hex(raw_bytes);
        self.root
            .join(kind.subdir())
            .join(format!("{hash}.{}", kind.extension()))
    }

    /// 查找历史 `.webp` 缓存文件路径（供摄影类槽位向后兼容复用）。
    fn legacy_webp_path_for_hash(&self, kind: ArtworkKind, hash: &str) -> Option<PathBuf> {
        if kind.preserves_alpha() {
            return None;
        }
        Some(self.root.join(kind.subdir()).join(format!("{hash}.webp")))
    }

    fn resolve_existing_cached(&self, kind: ArtworkKind, hash: &str) -> Option<PathBuf> {
        let primary = self
            .root
            .join(kind.subdir())
            .join(format!("{hash}.{}", kind.extension()));
        if is_non_empty_file(&primary) {
            return Some(primary);
        }
        if let Some(legacy) = self.legacy_webp_path_for_hash(kind, hash) {
            if is_non_empty_file(&legacy) {
                return Some(legacy);
            }
        }
        None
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

    /// 下载远端图片、按类型缩放转码并返回缓存路径与像素尺寸。
    ///
    /// 若相同 URL 的新版 `.jpg` 或历史 `.webp` 缓存已存在且非空，直接命中去重返回并读取头信息尺寸。
    pub async fn fetch_and_cache_with_dimensions(
        &self,
        kind: ArtworkKind,
        url: &str,
    ) -> Result<CachedArtwork> {
        let hash = sha256_hex(url.trim().as_bytes());
        if let Some(existing) = self.resolve_existing_cached(kind, &hash) {
            let (width, height) = read_image_dimensions(&existing);
            return Ok(CachedArtwork {
                path: existing,
                width,
                height,
            });
        }

        let target = self
            .root
            .join(kind.subdir())
            .join(format!("{hash}.{}", kind.extension()));
        let raw_bytes = self.download_bytes(url).await?;
        self.encode_for_kind_and_write_atomic(target, kind, raw_bytes)
            .await
    }

    /// 下载远端图片、等比缩放并按类型编码写入缓存（摄影类 JPEG Q84，ClearLogo 无损 RGBA WebP）。
    pub async fn fetch_and_cache(&self, kind: ArtworkKind, url: &str) -> Result<PathBuf> {
        self.fetch_and_cache_with_dimensions(kind, url)
            .await
            .map(|c| c.path)
    }

    /// 将已获取的原始图片字节按类型转码并按内容 SHA-256 去重写入缓存，同时返回像素尺寸。
    pub async fn store_bytes_with_dimensions(
        &self,
        kind: ArtworkKind,
        raw_bytes: Vec<u8>,
    ) -> Result<CachedArtwork> {
        if raw_bytes.is_empty() {
            return Err(FiraError::invalid("artwork bytes are empty"));
        }
        let hash = sha256_hex(&raw_bytes);
        if let Some(existing) = self.resolve_existing_cached(kind, &hash) {
            let (width, height) = read_image_dimensions(&existing);
            return Ok(CachedArtwork {
                path: existing,
                width,
                height,
            });
        }

        let target = self
            .root
            .join(kind.subdir())
            .join(format!("{hash}.{}", kind.extension()));
        self.encode_for_kind_and_write_atomic(target, kind, raw_bytes)
            .await
    }

    /// 将已获取的原始图片字节按类型转码并按内容 SHA-256 去重写入缓存。
    pub async fn store_bytes(&self, kind: ArtworkKind, raw_bytes: Vec<u8>) -> Result<PathBuf> {
        self.store_bytes_with_dimensions(kind, raw_bytes)
            .await
            .map(|c| c.path)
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

    async fn encode_for_kind_and_write_atomic(
        &self,
        target: PathBuf,
        kind: ArtworkKind,
        raw_bytes: Vec<u8>,
    ) -> Result<CachedArtwork> {
        tokio::task::spawn_blocking(move || {
            let (encoded, width, height) = transcode_for_kind(kind, &raw_bytes)?;
            atomic_write(&target, &encoded)?;
            Ok(CachedArtwork {
                path: target,
                width,
                height,
            })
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

fn decode_with_limits(raw_bytes: &[u8]) -> Result<image::DynamicImage> {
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

    if decoded.width() == 0 || decoded.height() == 0 {
        return Err(FiraError::new(
            ErrorCode::Decode,
            "decoded image has zero dimensions",
        ));
    }
    Ok(decoded)
}

fn resize_down_to_width(img: image::DynamicImage, max_width: u32) -> image::DynamicImage {
    let (src_w, src_h) = (img.width(), img.height());
    if max_width > 0 && src_w > max_width {
        let ratio = f64::from(max_width) / f64::from(src_w);
        let new_h = ((f64::from(src_h) * ratio).round() as u32).max(1);
        img.resize_exact(max_width, new_h, RESIZE_FILTER)
    } else {
        img
    }
}

/// 按艺术图槽位选择最优编码格式（摄影类有损 JPEG Q84；ClearLogo 无损 RGBA WebP）并返回输出尺寸。
pub fn transcode_for_kind(kind: ArtworkKind, raw_bytes: &[u8]) -> Result<(Vec<u8>, u32, u32)> {
    if kind.preserves_alpha() {
        transcode_to_webp_rgba(raw_bytes, kind.max_width())
    } else {
        transcode_to_jpeg_sized(raw_bytes, kind.max_width(), DEFAULT_JPEG_QUALITY)
    }
}

/// 解码图片、按最大宽度等比缩小（不放大），并以指定质量编码为有损 JPEG，返回 `(bytes, width, height)`。
pub fn transcode_to_jpeg_sized(
    raw_bytes: &[u8],
    max_width: u32,
    quality: u8,
) -> Result<(Vec<u8>, u32, u32)> {
    let decoded = decode_with_limits(raw_bytes)?;
    let resized = resize_down_to_width(decoded, max_width);
    let (w, h) = (resized.width(), resized.height());
    let rgb = resized.to_rgb8();
    let mut out = Vec::with_capacity(32 * 1024);
    let mut encoder =
        image::codecs::jpeg::JpegEncoder::new_with_quality(&mut out, quality.clamp(1, 100));
    encoder
        .encode(rgb.as_raw(), w, h, image::ExtendedColorType::Rgb8)
        .map_err(|e| FiraError::internal(format!("JPEG encode failed: {e}")))?;
    Ok((out, w, h))
}

/// 解码图片、按最大宽度等比缩小（不放大），并编码为保留 Alpha 通道的无损 RGBA WebP（专用于 ClearLogo）。
pub fn transcode_to_webp_rgba(raw_bytes: &[u8], max_width: u32) -> Result<(Vec<u8>, u32, u32)> {
    let decoded = decode_with_limits(raw_bytes)?;
    let resized = resize_down_to_width(decoded, max_width);
    let (w, h) = (resized.width(), resized.height());
    let rgba = resized.to_rgba8();
    let mut out = Vec::with_capacity(32 * 1024);
    image::codecs::webp::WebPEncoder::new_lossless(&mut out)
        .encode(rgba.as_raw(), w, h, image::ExtendedColorType::Rgba8)
        .map_err(|e| FiraError::internal(format!("WebP RGBA encode failed: {e}")))?;
    Ok((out, w, h))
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
    let ratio = sanitize_crop_ratio(width_ratio);
    let decoded = decode_with_limits(raw_bytes)?;
    let (src_w, src_h) = (decoded.width(), decoded.height());

    let aspect = src_w as f32 / src_h as f32;
    let working = if aspect >= LANDSCAPE_CROP_MIN_ASPECT {
        let crop_w = ((src_w as f32) * ratio).round().clamp(1.0, src_w as f32) as u32;
        let x = src_w.saturating_sub(crop_w);
        let view = image::imageops::crop_imm(&decoded, x, 0, crop_w, src_h);
        image::DynamicImage::ImageRgba8(view.to_image())
    } else {
        decoded
    };

    let resized = resize_down_to_width(working, max_width);
    let (w, h) = (resized.width(), resized.height());
    let rgb = resized.to_rgb8();
    let mut out = Vec::with_capacity(32 * 1024);
    image::codecs::webp::WebPEncoder::new_lossless(&mut out)
        .encode(rgb.as_raw(), w, h, image::ExtendedColorType::Rgb8)
        .map_err(|e| FiraError::internal(format!("WebP encode failed: {e}")))?;

    Ok(out)
}

/// 解码原始图片字节、按最大宽度等比缩小（不放大），并编码为无损 WebP 字节流（向后兼容接口）。
pub fn transcode_to_webp(raw_bytes: &[u8], max_width: u32) -> Result<Vec<u8>> {
    let decoded = decode_with_limits(raw_bytes)?;
    let resized = resize_down_to_width(decoded, max_width);
    let (w, h) = (resized.width(), resized.height());
    let rgb = resized.to_rgb8();
    let mut out = Vec::with_capacity(32 * 1024);
    image::codecs::webp::WebPEncoder::new_lossless(&mut out)
        .encode(rgb.as_raw(), w, h, image::ExtendedColorType::Rgb8)
        .map_err(|e| FiraError::internal(format!("WebP encode failed: {e}")))?;

    Ok(out)
}

/// 仅解析文件头快速获取已缓存图片的 `(width, height)`。
pub fn read_image_dimensions(path: &Path) -> (u32, u32) {
    image::image_dimensions(path).unwrap_or((0, 0))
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
            image::Rgb([(x % 256) as u8, (y % 256) as u8, ((x ^ y) % 256) as u8])
        });
        let mut buf = Vec::new();
        let dyn_img = image::DynamicImage::ImageRgb8(img);
        dyn_img
            .write_to(&mut Cursor::new(&mut buf), image::ImageFormat::Png)
            .expect("encode png");
        buf
    }

    fn sample_rgba_logo(width: u32, height: u32) -> Vec<u8> {
        let img = image::RgbaImage::from_fn(width, height, |x, _y| {
            if x < width / 2 {
                image::Rgba([255, 255, 255, 255])
            } else {
                image::Rgba([0, 0, 0, 0])
            }
        });
        let mut buf = Vec::new();
        image::DynamicImage::ImageRgba8(img)
            .write_to(&mut Cursor::new(&mut buf), image::ImageFormat::Png)
            .expect("encode rgba png");
        buf
    }

    #[test]
    fn artwork_kind_dimensions_and_extensions() {
        assert_eq!(ArtworkKind::Poster.max_width(), 600);
        assert_eq!(ArtworkKind::Backdrop.max_width(), 1280);
        assert_eq!(ArtworkKind::ClearLogo.max_width(), 500);
        assert_eq!(ArtworkKind::SeasonPoster.max_width(), 600);
        assert_eq!(ArtworkKind::EpisodeStill.max_width(), 780);
        assert_eq!(ArtworkKind::ActorAvatar.max_width(), 300);

        assert_eq!(ArtworkKind::Poster.extension(), "jpg");
        assert_eq!(ArtworkKind::Backdrop.extension(), "jpg");
        assert_eq!(ArtworkKind::SeasonPoster.extension(), "jpg");
        assert_eq!(ArtworkKind::EpisodeStill.extension(), "jpg");
        assert_eq!(ArtworkKind::ActorAvatar.extension(), "jpg");
        assert_eq!(ArtworkKind::ClearLogo.extension(), "webp");
        assert!(ArtworkKind::ClearLogo.preserves_alpha());
        assert!(!ArtworkKind::Poster.preserves_alpha());
    }

    #[test]
    fn photographic_slots_encode_lossy_jpeg_smaller_than_lossless_webp() {
        let png = sample_png(900, 1350);
        let (jpg, w, h) = transcode_for_kind(ArtworkKind::Poster, &png).expect("jpeg poster");
        assert_eq!((w, h), (600, 900));
        assert!(jpg.starts_with(&[0xFF, 0xD8, 0xFF]), "must be JPEG");

        let webp_lossless = transcode_to_webp(&png, POSTER_MAX_WIDTH).expect("lossless webp");
        assert!(
            jpg.len() < webp_lossless.len(),
            "JPEG Q84 ({}B) should be smaller than lossless WebP ({}B)",
            jpg.len(),
            webp_lossless.len()
        );
    }

    #[test]
    fn clearlogo_preserves_alpha_in_lossless_rgba_webp() {
        let png = sample_rgba_logo(800, 200);
        let (webp, w, h) = transcode_for_kind(ArtworkKind::ClearLogo, &png).expect("webp logo");
        assert_eq!((w, h), (500, 125));
        assert!(webp.starts_with(b"RIFF"));
        let decoded = image::load_from_memory(&webp)
            .expect("decode webp logo")
            .to_rgba8();
        assert_eq!(decoded.get_pixel(10, 10).0[3], 255);
        assert_eq!(decoded.get_pixel(490, 10).0[3], 0);
    }

    #[test]
    fn cache_reuses_legacy_webp_file_and_returns_dimensions() {
        let dir = std::env::temp_dir().join(format!(
            "fira_art_legacy_webp_{}_{}",
            std::process::id(),
            TMP_SEQ.fetch_add(1, Ordering::Relaxed)
        ));
        let cache = ArtworkCache::new(&dir).expect("cache");
        let raw = sample_png(400, 600);
        let hash = sha256_hex(&raw);
        let legacy_path = dir.join("posters").join(format!("{hash}.webp"));
        std::fs::create_dir_all(legacy_path.parent().unwrap()).unwrap();
        let webp = transcode_to_webp(&raw, POSTER_MAX_WIDTH).expect("legacy webp");
        std::fs::write(&legacy_path, &webp).unwrap();

        let rt = tokio::runtime::Runtime::new().unwrap();
        let cached = rt
            .block_on(cache.store_bytes_with_dimensions(ArtworkKind::Poster, raw))
            .expect("reuse legacy");
        assert_eq!(cached.path, legacy_path);
        assert_eq!((cached.width, cached.height), (400, 600));

        let _ = std::fs::remove_dir_all(&dir);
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
