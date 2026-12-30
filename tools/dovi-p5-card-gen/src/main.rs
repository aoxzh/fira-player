// SPDX-License-Identifier: MPL-2.0
//! Standalone OSS-backed Dolby Vision Profile 5 + RPU Synthetic Color Card Generator & Verifier.
//!
//! Uses:
//! - MIT `dolby_vision` crate (`quietvoid/dovi_tool`) for spec-compliant Profile 5 `DoviRpu`
//!   construction, UNSPEC62 NALU serialization (`write_hevc_unspec62_nalu`), and CRC/syntax
//!   verification (`parse_unspec62_nalu`).
//! - Exact inverse of `libplacebo`'s `PL_COLOR_SYSTEM_DOLBYVISION` (`src/colorspace.c` &
//!   `src/shaders/colorspace.c`) matching `Profile5::dm_data()` RPU matrices to compute 10-bit
//!   IPTPQc2 pixel codewords for 6 ITU-R BT.2408 (203-nit diffuse white) calibrated swatches.
//! - External OSS HEVC Main 10 encoder (BSD-3-Clause `kvazaar` 10-bit or `ffmpeg`) + faststart
//!   ISOBMFF `dvh1`/`hvcC`/`dvcC` muxer (`MP4Box` or `ffmpeg`).

#![forbid(unsafe_code)]

use std::env;
use std::fs::{self, File};
use std::io::{BufWriter, Write};
use std::path::{Path, PathBuf};
use std::process::Command;

use anyhow::{anyhow, bail, ensure, Context, Result};
use dolby_vision::rpu::dovi_rpu::DoviRpu;
use dolby_vision::rpu::extension_metadata::blocks::{
    ExtMetadataBlock, ExtMetadataBlockLevel1, ExtMetadataBlockLevel5, ExtMetadataBlockLevel6,
};
use dolby_vision::rpu::generate::{GenerateConfig, GenerateProfile, VideoShot};
use dolby_vision::rpu::vdr_dm_data::CmVersion;

const WIDTH: usize = 1280;
const HEIGHT: usize = 720;
const FPS: u32 = 24;
const NUM_FRAMES: usize = 48; // 2.0 seconds @ 24 fps
const DEFAULT_MAX_BYTES: usize = 50 * 1024; // 50 KiB (51,200 bytes)
const DIFFUSE_WHITE_NITS: f64 = 203.0;
const PQ_PEAK_NITS: f64 = 10_000.0;

// 16-pixel aligned 3x2 swatch grid on 1280x720 canvas:
//   X: 80 + 352 + 32 + 352 + 32 + 352 + 80 = 1280
//   Y: 64 + 272 + 48 + 272 + 64 = 720
const MARGIN_X: usize = 80;
const GAP_X: usize = 32;
const SWATCH_W: usize = 352;
const MARGIN_Y: usize = 64;
const GAP_Y: usize = 48;
const SWATCH_H: usize = 272;
const BORDER_PX: usize = 4;

// Subtle bottom neutral motion progress bar (outside all 6 swatches, chroma-2px aligned)
const BAR_Y0: usize = 684;
const BAR_Y1: usize = 692;
const BAR_X0: usize = MARGIN_X;
const BAR_X1: usize = WIDTH - MARGIN_X;
const BAR_PILL_W: usize = 32;

// Exact Profile 5 RPU matrices from `dolby_vision::rpu::profiles::profile5::Profile5::dm_data()`:
// ycc_to_rgb (Q3.13, / 8192)
const YCC_TO_RGB_Q13: [[f64; 3]; 3] = [
    [1.0, 799.0 / 8192.0, 1681.0 / 8192.0],
    [1.0, -933.0 / 8192.0, 1091.0 / 8192.0],
    [1.0, 267.0 / 8192.0, -5545.0 / 8192.0],
];
// ycc_to_rgb_offset (Q4.28, / 2^28)
const YCC_TO_RGB_OFFSET: [f64; 3] = [
    0.0,
    134_217_728.0 / 268_435_456.0,
    134_217_728.0 / 268_435_456.0,
];
// rgb_to_lms (Q2.14, / 16384): inverse 4% Dolby crosstalk matrix
const RGB_TO_LMS_Q14: [[f64; 3]; 3] = [
    [17081.0 / 16384.0, -349.0 / 16384.0, -349.0 / 16384.0],
    [-349.0 / 16384.0, 17081.0 / 16384.0, -349.0 / 16384.0],
    [-349.0 / 16384.0, -349.0 / 16384.0, 17081.0 / 16384.0],
];
// Exact BT.2020-referred HPE LMS -> Linear BT.2020 matrix from libplacebo `src/shaders/colorspace.c`
#[allow(clippy::excessive_precision)]
const LIBPLACEBO_DOVI_LMS2RGB: [[f64; 3]; 3] = [
    [3.064396767855625, -2.165961226711146, 0.1015574148869036],
    [
        -0.65613130540261551,
        1.7855694129834121,
        -0.12943951030147041,
    ],
    [
        0.017360633500538487,
        -0.047244531564539943,
        1.0298894699757705,
    ],
];
// ITU-R BT.709 (sRGB) linear -> ITU-R BT.2020 linear primaries matrix
const BT709_TO_BT2020: [[f64; 3]; 3] = [
    [0.6274038959, 0.3292830384, 0.0433130657],
    [0.0690972894, 0.9195403951, 0.0113623156],
    [0.0163914389, 0.0880133079, 0.8955952532],
];

// ST.2084 PQ constants
const PQ_M1: f64 = 2610.0 / 16384.0;
const PQ_M2: f64 = 2523.0 / 4096.0 * 128.0;
const PQ_C1: f64 = 3424.0 / 4096.0;
const PQ_C2: f64 = 2413.0 / 4096.0 * 32.0;
const PQ_C3: f64 = 2392.0 / 4096.0 * 32.0;

// Level 1 & source luminance metadata (203-nit diffuse white scene; no highlight rolloff)
const RPU_SOURCE_MIN_PQ: u16 = 0;
const RPU_SOURCE_MAX_PQ: u16 = 2378; // PQ(203 / 10000) * 4095 = 2377.9
const RPU_L1_MIN_PQ: u16 = 0;
const RPU_L1_MAX_PQ: u16 = 2350; // ~189 nits (above highest swatch #EBEBEB @ 168.7 nits)
const RPU_L1_AVG_PQ: u16 = 1500;

#[derive(Debug, Clone, Copy)]
struct SwatchSpec {
    index: usize,
    name: &'static str,
    srgb: [u8; 3],
    col: usize,
    row: usize,
}

impl SwatchSpec {
    const fn rect(&self) -> (usize, usize, usize, usize) {
        let x0 = MARGIN_X + self.col * (SWATCH_W + GAP_X);
        let y0 = MARGIN_Y + self.row * (SWATCH_H + GAP_Y);
        (x0, y0, x0 + SWATCH_W, y0 + SWATCH_H)
    }

    const fn center_px(&self) -> (usize, usize) {
        let (x0, y0, x1, y1) = self.rect();
        ((x0 + x1) / 2, (y0 + y1) / 2)
    }

    fn center_norm(&self) -> (f64, f64) {
        let (cx, cy) = self.center_px();
        (cx as f64 / WIDTH as f64, cy as f64 / HEIGHT as f64)
    }

    fn hex(&self) -> String {
        format!(
            "#{:02X}{:02X}{:02X}",
            self.srgb[0], self.srgb[1], self.srgb[2]
        )
    }
}

const SWATCHES: [SwatchSpec; 6] = [
    SwatchSpec {
        index: 1,
        name: "Diffuse White",
        srgb: [0xEB, 0xEB, 0xEB],
        col: 0,
        row: 0,
    },
    SwatchSpec {
        index: 2,
        name: "Neutral Gray 18%",
        srgb: [0x76, 0x76, 0x76],
        col: 1,
        row: 0,
    },
    SwatchSpec {
        index: 3,
        name: "Cinema Red",
        srgb: [0xE5, 0x39, 0x35],
        col: 2,
        row: 0,
    },
    SwatchSpec {
        index: 4,
        name: "Emerald Green",
        srgb: [0x2E, 0x9E, 0x5B],
        col: 0,
        row: 1,
    },
    SwatchSpec {
        index: 5,
        name: "Cobalt Blue",
        srgb: [0x1E, 0x88, 0xE5],
        col: 1,
        row: 1,
    },
    SwatchSpec {
        index: 6,
        name: "Warm Skin",
        srgb: [0xE0, 0x9A, 0x6C],
        col: 2,
        row: 1,
    },
];

const BG_SRGB: [u8; 3] = [0x18, 0x18, 0x18];
const BORDER_SRGB: [u8; 3] = [0x3A, 0x3A, 0x3A];
const BAR_TRACK_SRGB: [u8; 3] = [0x2A, 0x2A, 0x2A];
const BAR_PILL_SRGB: [u8; 3] = [0xB8, 0xB8, 0xB8];

// ---------------------------------------------------------------------------
// Exact IPTPQc2 Color Pipeline (Inverse & Forward Verification)
// ---------------------------------------------------------------------------

fn matmul3(a: [[f64; 3]; 3], b: [[f64; 3]; 3]) -> [[f64; 3]; 3] {
    let mut out = [[0.0; 3]; 3];
    for i in 0..3 {
        for j in 0..3 {
            out[i][j] = a[i][0] * b[0][j] + a[i][1] * b[1][j] + a[i][2] * b[2][j];
        }
    }
    out
}

fn matvec3(m: [[f64; 3]; 3], v: [f64; 3]) -> [f64; 3] {
    [
        m[0][0] * v[0] + m[0][1] * v[1] + m[0][2] * v[2],
        m[1][0] * v[0] + m[1][1] * v[1] + m[1][2] * v[2],
        m[2][0] * v[0] + m[2][1] * v[1] + m[2][2] * v[2],
    ]
}

fn inv3(m: [[f64; 3]; 3]) -> [[f64; 3]; 3] {
    let [[a, b, c], [d, e, f], [g, h, i]] = m;
    let det = a * (e * i - f * h) - b * (d * i - f * g) + c * (d * h - e * g);
    [
        [
            (e * i - f * h) / det,
            (c * h - b * i) / det,
            (b * f - c * e) / det,
        ],
        [
            (f * g - d * i) / det,
            (a * i - c * g) / det,
            (c * d - a * f) / det,
        ],
        [
            (d * h - e * g) / det,
            (b * g - a * h) / det,
            (a * e - b * d) / det,
        ],
    ]
}

fn srgb_to_linear(c: u8) -> f64 {
    let s = c as f64 / 255.0;
    if s <= 0.04045 {
        s / 12.92
    } else {
        ((s + 0.055) / 1.055).powf(2.4)
    }
}

fn linear_to_srgb(v: f64) -> u8 {
    let clamped = v.clamp(0.0, 1.0);
    let s = if clamped <= 0.0031308 {
        12.92 * clamped
    } else {
        1.055 * clamped.powf(1.0 / 2.4) - 0.055
    };
    (s.clamp(0.0, 1.0) * 255.0).round() as u8
}

fn pq_oetf(linear_norm: f64) -> f64 {
    let y = linear_norm.clamp(0.0, 1.0);
    let ym1 = y.powf(PQ_M1);
    ((PQ_C1 + PQ_C2 * ym1) / (1.0 + PQ_C3 * ym1)).powf(PQ_M2)
}

fn pq_eotf(v: f64) -> f64 {
    let x = v.clamp(0.0, 1.0);
    let p = x.powf(1.0 / PQ_M2);
    let num = (p - PQ_C1).max(0.0);
    if num <= 0.0 {
        return 0.0;
    }
    let den = (PQ_C2 - PQ_C3 * p).max(1e-12);
    (num / den).powf(1.0 / PQ_M1)
}

/// Converts a calibrated sRGB target color (diffuse white = 203 nits) into exact 10-bit
/// full-range Dolby Vision Profile 5 IPTPQc2 codewords `[Y, U, V]` in `0..=1023`.
///
/// Exact mathematical inverse of `libplacebo`'s `PL_COLOR_SYSTEM_DOLBYVISION` shader pipeline
/// when paired with `dolby_vision::rpu::profiles::profile5::Profile5::dm_data()`.
fn srgb_to_ipt_pq_c2_10bit(srgb: [u8; 3]) -> [u16; 3] {
    let lin709 = [
        srgb_to_linear(srgb[0]),
        srgb_to_linear(srgb[1]),
        srgb_to_linear(srgb[2]),
    ];
    let lin2020_scaled = matvec3(BT709_TO_BT2020, lin709);
    let scale = DIFFUSE_WHITE_NITS / PQ_PEAK_NITS;
    let lin2020 = [
        lin2020_scaled[0] * scale,
        lin2020_scaled[1] * scale,
        lin2020_scaled[2] * scale,
    ];

    let m_lms_to_2020 = matmul3(LIBPLACEBO_DOVI_LMS2RGB, RGB_TO_LMS_Q14);
    let m_2020_to_lms = inv3(m_lms_to_2020);
    let lms_c2 = matvec3(m_2020_to_lms, lin2020);
    let lms_pq = [pq_oetf(lms_c2[0]), pq_oetf(lms_c2[1]), pq_oetf(lms_c2[2])];

    let m_nl_inv = inv3(YCC_TO_RGB_Q13);
    let ipt_centered = matvec3(m_nl_inv, lms_pq);
    let ipt = [
        ipt_centered[0] + YCC_TO_RGB_OFFSET[0],
        ipt_centered[1] + YCC_TO_RGB_OFFSET[1],
        ipt_centered[2] + YCC_TO_RGB_OFFSET[2],
    ];

    // libplacebo scales BL codewords by 1 / 2^bl_bit_depth = 1 / 1024.0 before reshaping
    [
        (ipt[0] * 1024.0).round().clamp(0.0, 1023.0) as u16,
        (ipt[1] * 1024.0).round().clamp(0.0, 1023.0) as u16,
        (ipt[2] * 1024.0).round().clamp(0.0, 1023.0) as u16,
    ]
}

/// Forward simulation of `libplacebo` (`PL_COLOR_SYSTEM_DOLBYVISION` + sRGB 203-nit display).
fn ipt_pq_c2_10bit_to_srgb_forward(yuv10: [u16; 3]) -> [u8; 3] {
    let ipt = [
        yuv10[0] as f64 / 1024.0,
        yuv10[1] as f64 / 1024.0,
        yuv10[2] as f64 / 1024.0,
    ];
    let shifted = [
        ipt[0] - YCC_TO_RGB_OFFSET[0],
        ipt[1] - YCC_TO_RGB_OFFSET[1],
        ipt[2] - YCC_TO_RGB_OFFSET[2],
    ];
    let lms_pq = matvec3(YCC_TO_RGB_Q13, shifted);
    let lms_c2 = [pq_eotf(lms_pq[0]), pq_eotf(lms_pq[1]), pq_eotf(lms_pq[2])];
    let m_lms_to_2020 = matmul3(LIBPLACEBO_DOVI_LMS2RGB, RGB_TO_LMS_Q14);
    let lin2020 = matvec3(m_lms_to_2020, lms_c2);
    let m_2020_to_709 = inv3(BT709_TO_BT2020);
    let lin709_raw = matvec3(m_2020_to_709, lin2020);
    let inv_scale = PQ_PEAK_NITS / DIFFUSE_WHITE_NITS;
    [
        linear_to_srgb(lin709_raw[0] * inv_scale),
        linear_to_srgb(lin709_raw[1] * inv_scale),
        linear_to_srgb(lin709_raw[2] * inv_scale),
    ]
}

/// Naive full-range BT.709 YCbCr decode showing the purple/green cast when DoVi P5 is NOT reshaped.
fn ipt_pq_c2_10bit_unreshaped_bt709(yuv10: [u16; 3]) -> [u8; 3] {
    let y = yuv10[0] as f64 / 1023.0;
    let cb = yuv10[1] as f64 / 1023.0 - 0.5;
    let cr = yuv10[2] as f64 / 1023.0 - 0.5;
    let r = (y + 1.5748 * cr).clamp(0.0, 1.0);
    let g = (y - 0.1873 * cb - 0.4681 * cr).clamp(0.0, 1.0);
    let b = (y + 1.8556 * cb).clamp(0.0, 1.0);
    [
        (r * 255.0).round() as u8,
        (g * 255.0).round() as u8,
        (b * 255.0).round() as u8,
    ]
}

// ---------------------------------------------------------------------------
// Raw 10-bit YUV420p10le Pattern Renderer
// ---------------------------------------------------------------------------

fn fill_rect_yuv420p10(
    y_plane: &mut [u16],
    u_plane: &mut [u16],
    v_plane: &mut [u16],
    (x0, y0, x1, y1): (usize, usize, usize, usize),
    yuv10: [u16; 3],
) {
    debug_assert!(
        x0.is_multiple_of(2)
            && y0.is_multiple_of(2)
            && x1.is_multiple_of(2)
            && y1.is_multiple_of(2)
    );
    for row in y0..y1 {
        let base = row * WIDTH;
        for col in x0..x1 {
            y_plane[base + col] = yuv10[0];
        }
    }
    let cw = WIDTH / 2;
    for row in (y0 / 2)..(y1 / 2) {
        let base = row * cw;
        for col in (x0 / 2)..(x1 / 2) {
            u_plane[base + col] = yuv10[1];
            v_plane[base + col] = yuv10[2];
        }
    }
}

fn write_yuv420p10le_sequence(path: &Path) -> Result<()> {
    let bg_yuv = srgb_to_ipt_pq_c2_10bit(BG_SRGB);
    let border_yuv = srgb_to_ipt_pq_c2_10bit(BORDER_SRGB);
    let track_yuv = srgb_to_ipt_pq_c2_10bit(BAR_TRACK_SRGB);
    let pill_yuv = srgb_to_ipt_pq_c2_10bit(BAR_PILL_SRGB);
    let swatch_yuvs: Vec<[u16; 3]> = SWATCHES
        .iter()
        .map(|s| srgb_to_ipt_pq_c2_10bit(s.srgb))
        .collect();

    let y_len = WIDTH * HEIGHT;
    let c_len = (WIDTH / 2) * (HEIGHT / 2);

    let mut base_y = vec![bg_yuv[0]; y_len];
    let mut base_u = vec![bg_yuv[1]; c_len];
    let mut base_v = vec![bg_yuv[2]; c_len];

    // Draw clean 4px neutral border + 352x272 calibrated interior for each swatch
    for (spec, &yuv) in SWATCHES.iter().zip(swatch_yuvs.iter()) {
        let (x0, y0, x1, y1) = spec.rect();
        fill_rect_yuv420p10(
            &mut base_y,
            &mut base_u,
            &mut base_v,
            (
                x0 - BORDER_PX,
                y0 - BORDER_PX,
                x1 + BORDER_PX,
                y1 + BORDER_PX,
            ),
            border_yuv,
        );
        fill_rect_yuv420p10(&mut base_y, &mut base_u, &mut base_v, (x0, y0, x1, y1), yuv);
    }

    // Draw subtle bottom neutral motion track
    fill_rect_yuv420p10(
        &mut base_y,
        &mut base_u,
        &mut base_v,
        (BAR_X0, BAR_Y0, BAR_X1, BAR_Y1),
        track_yuv,
    );

    let file = File::create(path).with_context(|| format!("create {}", path.display()))?;
    let mut writer = BufWriter::with_capacity(1 << 20, file);

    let mut frame_y = vec![0u16; y_len];
    let mut frame_u = vec![0u16; c_len];
    let mut frame_v = vec![0u16; c_len];
    let mut row_bytes = Vec::with_capacity(y_len * 2);

    let travel = (BAR_X1 - BAR_X0) - BAR_PILL_W;

    for frame_idx in 0..NUM_FRAMES {
        frame_y.copy_from_slice(&base_y);
        frame_u.copy_from_slice(&base_u);
        frame_v.copy_from_slice(&base_v);

        // Even-aligned motion pill position across 48 frames (2.0 s loop)
        let raw_off = if NUM_FRAMES > 1 {
            (frame_idx * travel) / (NUM_FRAMES - 1)
        } else {
            0
        };
        let px0 = BAR_X0 + (raw_off & !1);
        let px1 = (px0 + BAR_PILL_W).min(BAR_X1) & !1;
        fill_rect_yuv420p10(
            &mut frame_y,
            &mut frame_u,
            &mut frame_v,
            (px0, BAR_Y0, px1, BAR_Y1),
            pill_yuv,
        );

        for plane in [&frame_y, &frame_u, &frame_v] {
            row_bytes.clear();
            for &sample in plane {
                row_bytes.extend_from_slice(&sample.to_le_bytes());
            }
            writer.write_all(&row_bytes)?;
        }
    }

    writer.flush()?;
    Ok(())
}

// ---------------------------------------------------------------------------
// MIT `dolby_vision` Profile 5 RPU Generation
// ---------------------------------------------------------------------------

fn build_profile5_rpus(num_frames: usize) -> Result<Vec<Vec<u8>>> {
    let l1 = ExtMetadataBlock::Level1(ExtMetadataBlockLevel1::new(
        RPU_L1_MIN_PQ,
        RPU_L1_MAX_PQ,
        RPU_L1_AVG_PQ,
    ));
    let config = GenerateConfig {
        cm_version: CmVersion::V29,
        profile: GenerateProfile::Profile5,
        length: num_frames,
        long_play_mode: false,
        source_min_pq: Some(RPU_SOURCE_MIN_PQ),
        source_max_pq: Some(RPU_SOURCE_MAX_PQ),
        level5: ExtMetadataBlockLevel5::default(),
        level6: Some(ExtMetadataBlockLevel6 {
            max_display_mastering_luminance: 1000,
            min_display_mastering_luminance: 1,
            max_content_light_level: 203,
            max_frame_average_light_level: 100,
        }),
        default_metadata_blocks: vec![l1],
        shots: vec![VideoShot {
            start: 0,
            duration: num_frames,
            ..Default::default()
        }],
        ..Default::default()
    };

    let rpus = config
        .generate_rpu_list()
        .context("dolby_vision GenerateConfig::generate_rpu_list failed")?;
    ensure!(
        rpus.len() == num_frames,
        "expected {num_frames} generated RPUs, got {}",
        rpus.len()
    );

    let mut encoded = Vec::with_capacity(num_frames);
    for (idx, rpu) in rpus.iter().enumerate() {
        let nalu = rpu
            .write_hevc_unspec62_nalu()
            .with_context(|| format!("write_hevc_unspec62_nalu failed on frame {idx}"))?;
        // Immediate round-trip sanity check via MIT dolby_vision parser
        let parsed = DoviRpu::parse_unspec62_nalu(&nalu)
            .with_context(|| format!("round-trip parse_unspec62_nalu failed on frame {idx}"))?;
        ensure!(
            parsed.dovi_profile == 5,
            "frame {idx}: expected guessed_profile 5, got {}",
            parsed.dovi_profile
        );
        encoded.push(nalu);
    }

    Ok(encoded)
}

// ---------------------------------------------------------------------------
// HEVC Annex-B Access Unit Parsing & UNSPEC62 Injection
// ---------------------------------------------------------------------------

fn parse_annex_b_nalus(bitstream: &[u8]) -> Vec<&[u8]> {
    let mut start_positions: Vec<(usize, usize)> = Vec::new();
    let mut i = 0usize;
    while i + 3 <= bitstream.len() {
        if i + 4 <= bitstream.len()
            && bitstream[i] == 0
            && bitstream[i + 1] == 0
            && bitstream[i + 2] == 0
            && bitstream[i + 3] == 1
        {
            start_positions.push((i, 4));
            i += 4;
        } else if bitstream[i] == 0 && bitstream[i + 1] == 0 && bitstream[i + 2] == 1 {
            start_positions.push((i, 3));
            i += 3;
        } else {
            i += 1;
        }
    }

    let mut nalus = Vec::with_capacity(start_positions.len());
    for idx in 0..start_positions.len() {
        let (sc_pos, sc_len) = start_positions[idx];
        let payload_start = sc_pos + sc_len;
        let payload_end = if idx + 1 < start_positions.len() {
            start_positions[idx + 1].0
        } else {
            bitstream.len()
        };
        if payload_start < payload_end {
            nalus.push(&bitstream[payload_start..payload_end]);
        }
    }
    nalus
}

fn hevc_nal_type(nalu: &[u8]) -> Option<u8> {
    nalu.first().map(|b| (b >> 1) & 0x3F)
}

fn is_hevc_vcl(nal_type: u8) -> bool {
    nal_type <= 31
}

/// Groups Annex-B HEVC NALUs into Access Units (ITU-T H.265 §7.4.2.4.4) and appends one
/// UNSPEC62 Dolby Vision RPU NALU at the end of every Access Unit.
fn inject_unspec62_into_annex_b(bitstream: &[u8], rpu_nalus: &[Vec<u8>]) -> Result<Vec<u8>> {
    let nalus = parse_annex_b_nalus(bitstream);
    ensure!(!nalus.is_empty(), "HEVC bitstream contains zero NAL units");

    let mut aus: Vec<Vec<&[u8]>> = Vec::new();
    let mut current_au: Vec<&[u8]> = Vec::new();
    let mut seen_vcl = false;

    for &nalu in &nalus {
        let nal_type = hevc_nal_type(nalu).ok_or_else(|| anyhow!("empty NALU"))?;
        // Skip any pre-existing UNSPEC62 or EOS/EOB NALUs
        if nal_type == 62 || nal_type == 36 || nal_type == 37 {
            continue;
        }

        let starts_new_au = if seen_vcl {
            if is_hevc_vcl(nal_type) {
                // first_slice_segment_in_pic_flag is MSB of byte 2 (first byte after 2B NAL header)
                nalu.get(2).map(|b| (b & 0x80) != 0).unwrap_or(false)
            } else {
                // AUD (35), VPS (32), SPS (33), PPS (34), PREFIX_SEI (39), UNSPEC48..55
                matches!(nal_type, 32..=35 | 39 | 41..=44 | 48..=55)
            }
        } else {
            false
        };

        if starts_new_au {
            aus.push(std::mem::take(&mut current_au));
            seen_vcl = false;
        }

        if is_hevc_vcl(nal_type) {
            seen_vcl = true;
        }
        current_au.push(nalu);
    }

    if !current_au.is_empty() && seen_vcl {
        aus.push(current_au);
    }

    ensure!(
        aus.len() == rpu_nalus.len(),
        "HEVC Access Unit count ({}) != RPU count ({})",
        aus.len(),
        rpu_nalus.len()
    );

    let mut out = Vec::with_capacity(bitstream.len() + rpu_nalus.len() * 80);
    for (au, rpu) in aus.iter().zip(rpu_nalus.iter()) {
        for &nalu in au {
            out.extend_from_slice(&[0, 0, 0, 1]);
            out.extend_from_slice(nalu);
        }
        out.extend_from_slice(&[0, 0, 0, 1]);
        out.extend_from_slice(rpu);
    }

    Ok(out)
}

// ---------------------------------------------------------------------------
// External OSS Encoder & Muxer Runner (Native or WSL)
// ---------------------------------------------------------------------------

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
enum EncoderChoice {
    Auto,
    Kvazaar,
    Ffmpeg,
}

#[derive(Debug, Clone)]
struct ExternalToolEnv {
    wsl_distro: Option<String>,
    kvazaar_bin: Option<String>,
    ffmpeg_bin: String,
    mp4box_bin: Option<String>,
}

impl ExternalToolEnv {
    fn to_tool_path(&self, path: &Path) -> Result<String> {
        let abs = fs::canonicalize(path).unwrap_or_else(|_| {
            if path.is_absolute() {
                path.to_path_buf()
            } else {
                env::current_dir().unwrap_or_default().join(path)
            }
        });
        let raw = abs.to_string_lossy().to_string();
        let cleaned = raw.strip_prefix(r"\\?\").unwrap_or(&raw);
        if self.wsl_distro.is_some() {
            // Convert `C:\foo\bar` -> `/mnt/c/foo/bar`
            let bytes = cleaned.as_bytes();
            if bytes.len() >= 3 && bytes[1] == b':' && (bytes[2] == b'\\' || bytes[2] == b'/') {
                let drive = (bytes[0] as char).to_ascii_lowercase();
                let rest = cleaned[3..].replace('\\', "/");
                return Ok(format!("/mnt/{drive}/{rest}"));
            }
            Ok(cleaned.replace('\\', "/"))
        } else {
            Ok(cleaned.to_string())
        }
    }

    fn run_checked(&self, program: &str, args: &[String]) -> Result<String> {
        let output = if let Some(distro) = &self.wsl_distro {
            let mut cmd = Command::new("wsl");
            cmd.arg("-d").arg(distro).arg("--").arg(program);
            for a in args {
                cmd.arg(a);
            }
            cmd.output()
                .with_context(|| format!("failed to launch `{program}` via WSL ({distro})"))?
        } else {
            Command::new(program)
                .args(args)
                .output()
                .with_context(|| format!("failed to launch `{program}`"))?
        };

        let stdout = String::from_utf8_lossy(&output.stdout).to_string();
        let stderr = String::from_utf8_lossy(&output.stderr).to_string();
        if !output.status.success() {
            bail!(
                "`{program}` exited with {}\nstdout:\n{stdout}\nstderr:\n{stderr}",
                output.status
            );
        }
        Ok(stdout)
    }

    fn probe_command(&self, program: &str, test_arg: &str) -> Option<String> {
        let output = if let Some(distro) = &self.wsl_distro {
            Command::new("wsl")
                .args(["-d", distro, "--", program, test_arg])
                .output()
                .ok()?
        } else {
            Command::new(program).arg(test_arg).output().ok()?
        };
        let combined = format!(
            "{}\n{}",
            String::from_utf8_lossy(&output.stdout),
            String::from_utf8_lossy(&output.stderr)
        );
        if output.status.success() || !combined.trim().is_empty() {
            Some(combined)
        } else {
            None
        }
    }

    fn kvazaar_supports_10bit(&self, kvazaar_bin: &str) -> bool {
        let probe_sh = format!(
            "command -v {kvazaar_bin} >/dev/null 2>&1 && \
             python3 -c 'open(\"/tmp/_kvz10_probe.yuv\",\"wb\").write(bytes(64*64*3))' && \
             {kvazaar_bin} -i /tmp/_kvz10_probe.yuv --input-res 64x64 --input-bitdepth 10 \
             -o /tmp/_kvz10_probe.hevc >/dev/null 2>&1 && \
             test -s /tmp/_kvz10_probe.hevc; rc=$?; \
             rm -f /tmp/_kvz10_probe.yuv /tmp/_kvz10_probe.hevc; exit $rc"
        );
        if let Some(distro) = &self.wsl_distro {
            Command::new("wsl")
                .args(["-d", distro, "--", "sh", "-c", &probe_sh])
                .status()
                .map(|s| s.success())
                .unwrap_or(false)
        } else {
            Command::new(kvazaar_bin)
                .arg("--version")
                .output()
                .map(|o| o.status.success())
                .unwrap_or(false)
        }
    }

    fn detect(
        wsl_distro_override: Option<String>,
        kvazaar_override: Option<String>,
    ) -> Result<Self> {
        // 1. Try native PATH first unless an explicit WSL distro was requested.
        if wsl_distro_override.is_none() {
            let native = Self {
                wsl_distro: None,
                kvazaar_bin: kvazaar_override.clone(),
                ffmpeg_bin: "ffmpeg".to_string(),
                mp4box_bin: None,
            };
            if native.probe_command("ffmpeg", "-version").is_some() {
                let mp4box = native
                    .probe_command("MP4Box", "-version")
                    .map(|_| "MP4Box".to_string());
                let kvz = kvazaar_override.or_else(|| {
                    native
                        .probe_command("kvazaar", "--version")
                        .map(|_| "kvazaar".to_string())
                });
                return Ok(Self {
                    wsl_distro: None,
                    kvazaar_bin: kvz,
                    ffmpeg_bin: "ffmpeg".to_string(),
                    mp4box_bin: mp4box,
                });
            }
        }

        // 2. Fallback to WSL on Windows (`Ubuntu-26.04` or user-specified distro)
        let distro = wsl_distro_override.unwrap_or_else(|| "Ubuntu-26.04".to_string());
        let wsl_env = Self {
            wsl_distro: Some(distro.clone()),
            kvazaar_bin: None,
            ffmpeg_bin: "ffmpeg".to_string(),
            mp4box_bin: None,
        };
        if wsl_env.probe_command("ffmpeg", "-version").is_none() {
            bail!(
                "Could not locate `ffmpeg` natively or in WSL distro `{distro}`. \
                 Install ffmpeg (and optionally 10-bit kvazaar / MP4Box) or pass --wsl-distro."
            );
        }

        let mp4box = wsl_env
            .probe_command("MP4Box", "-version")
            .and_then(|s| (!s.contains("not found")).then(|| "MP4Box".to_string()));
        let kvz = if let Some(k) = kvazaar_override {
            Some(k)
        } else if wsl_env.kvazaar_supports_10bit("kvazaar10") {
            Some("kvazaar10".to_string())
        } else if wsl_env.kvazaar_supports_10bit("kvazaar") {
            Some("kvazaar".to_string())
        } else {
            None
        };

        Ok(Self {
            wsl_distro: Some(distro),
            kvazaar_bin: kvz,
            ffmpeg_bin: "ffmpeg".to_string(),
            mp4box_bin: mp4box,
        })
    }
}

fn encode_hevc_main10(
    tools: &ExternalToolEnv,
    encoder: EncoderChoice,
    yuv_path: &Path,
    hevc_out_path: &Path,
) -> Result<&'static str> {
    let yuv_arg = tools.to_tool_path(yuv_path)?;
    let hevc_arg = tools.to_tool_path(hevc_out_path)?;

    let use_kvazaar = match encoder {
        EncoderChoice::Kvazaar => {
            if tools.kvazaar_bin.is_none() {
                bail!("--encoder kvazaar requested, but no 10-bit kvazaar binary was found");
            }
            true
        }
        EncoderChoice::Ffmpeg => false,
        EncoderChoice::Auto => tools.kvazaar_bin.is_some(),
    };

    if use_kvazaar {
        let kvz = tools.kvazaar_bin.as_deref().unwrap_or("kvazaar");
        // BSD-3-Clause Kvazaar HEVC Main 10 encode:
        // - 10-bit 4:2:0 full range (`--range pc`)
        // - Profile 5 requires VUI colorprim=2(undef), transfer=2(undef), colormatrix=2(undef)
        // - Clean closed GOP, 24fps, high fidelity QP=12 for razor-sharp swatch accuracy
        let args = vec![
            "-i".to_string(),
            yuv_arg,
            "--input-res".to_string(),
            format!("{WIDTH}x{HEIGHT}"),
            "--input-bitdepth".to_string(),
            "10".to_string(),
            "--input-fps".to_string(),
            FPS.to_string(),
            "--frames".to_string(),
            NUM_FRAMES.to_string(),
            "-q".to_string(),
            "12".to_string(),
            "-p".to_string(),
            FPS.to_string(),
            "--no-open-gop".to_string(),
            "--gop".to_string(),
            "0".to_string(),
            "--range".to_string(),
            "pc".to_string(),
            "--colorprim".to_string(),
            "undef".to_string(),
            "--transfer".to_string(),
            "undef".to_string(),
            "--colormatrix".to_string(),
            "undef".to_string(),
            "--no-info".to_string(),
            "-o".to_string(),
            hevc_arg,
        ];
        tools
            .run_checked(kvz, &args)
            .context("kvazaar 10-bit HEVC Main 10 encode failed")?;
        Ok("kvazaar (BSD-3-Clause, Main 10)")
    } else {
        // FFmpeg HEVC Main 10 encode (`no-info=1`, full range, VUI undef 2/2/2, zero B-frames)
        let args = vec![
            "-y".to_string(),
            "-hide_banner".to_string(),
            "-loglevel".to_string(),
            "error".to_string(),
            "-f".to_string(),
            "rawvideo".to_string(),
            "-pix_fmt".to_string(),
            "yuv420p10le".to_string(),
            "-s:v".to_string(),
            format!("{WIDTH}x{HEIGHT}"),
            "-r".to_string(),
            FPS.to_string(),
            "-i".to_string(),
            yuv_arg,
            "-frames:v".to_string(),
            NUM_FRAMES.to_string(),
            "-c:v".to_string(),
            "libx265".to_string(),
            "-profile:v".to_string(),
            "main10".to_string(),
            "-pix_fmt".to_string(),
            "yuv420p10le".to_string(),
            "-crf".to_string(),
            "10".to_string(),
            "-preset".to_string(),
            "slow".to_string(),
            "-x265-params".to_string(),
            format!(
                "no-info=1:range=full:colorprim=undef:transfer=undef:colormatrix=undef:\
                 keyint={FPS}:min-keyint={FPS}:bframes=0:repeat-headers=1:log-level=error"
            ),
            "-f".to_string(),
            "hevc".to_string(),
            hevc_arg,
        ];
        tools
            .run_checked(&tools.ffmpeg_bin, &args)
            .context("ffmpeg HEVC Main 10 encode failed")?;
        Ok("ffmpeg/libx265 (Main 10, no-info)")
    }
}

fn build_dvcc_box(profile: u8, level: u8, compat_id: u8) -> [u8; 32] {
    let mut box_bytes = [0u8; 32];
    box_bytes[0..4].copy_from_slice(&32u32.to_be_bytes());
    box_bytes[4..8].copy_from_slice(b"dvcC");
    // 24-byte DOVIDecoderConfigurationRecord (Dolby Vision ISOBMFF spec §3.2)
    box_bytes[8] = 1; // dv_version_major
    box_bytes[9] = 0; // dv_version_minor
    box_bytes[10] = (profile << 1) | ((level >> 5) & 0x01);
    box_bytes[11] = ((level & 0x1F) << 3) | 0x04 | 0x01; // rpu=1, el=0, bl=1
    box_bytes[12] = compat_id << 4;
    box_bytes
}

/// Inserts a standard 32-byte `dvcC` box (Profile 5, Level 1, RPU=1, EL=0, BL=1, compat=0)
/// into the `dvh1` VisualSampleEntry when the muxer (e.g. `ffmpeg` remuxing raw Annex-B HEVC)
/// omitted it, updating all ancestor box sizes and shifting `stco`/`co64` offsets for faststart.
fn ensure_dvcc_box_in_mp4(mp4_bytes: Vec<u8>) -> Result<Vec<u8>> {
    // Parse top-level boxes
    let mut top_boxes: Vec<([u8; 4], usize, usize)> = Vec::new();
    let mut pos = 0usize;
    while let Some(b) = read_mp4_box(&mp4_bytes, pos)? {
        top_boxes.push((b.fourcc, b.offset, b.end));
        pos = b.end;
    }

    let &(_, moov_start, moov_end) = top_boxes
        .iter()
        .find(|(cc, _, _)| cc == b"moov")
        .ok_or_else(|| anyhow!("missing moov box"))?;
    let mdat_start = top_boxes
        .iter()
        .find(|(cc, _, _)| cc == b"mdat")
        .map(|(_, s, _)| *s)
        .ok_or_else(|| anyhow!("missing mdat box"))?;
    let moov_before_mdat = moov_start < mdat_start;

    let moov_payload = read_mp4_box(&mp4_bytes, moov_start)?
        .ok_or_else(|| anyhow!("unreadable moov box"))?
        .payload;

    // Locate `dvh1` inside video trak and check if `dvcC` already exists
    let mut patched_moov_children = Vec::with_capacity(moov_payload.len() + 32);
    let mut inserted_dvcc = false;
    let mut already_has_dvcc = false;

    let mut tpos = 0usize;
    while let Some(child) = read_mp4_box(moov_payload, tpos)? {
        if &child.fourcc == b"trak" && !inserted_dvcc && !already_has_dvcc {
            let (new_trak_payload, did_insert, had_dvcc) = patch_trak_add_dvcc(child.payload)?;
            already_has_dvcc = had_dvcc;
            inserted_dvcc = did_insert;
            if did_insert {
                write_box(&mut patched_moov_children, b"trak", &new_trak_payload);
            } else {
                patched_moov_children.extend_from_slice(&moov_payload[child.offset..child.end]);
            }
        } else {
            patched_moov_children.extend_from_slice(&moov_payload[child.offset..child.end]);
        }
        tpos = child.end;
    }

    if already_has_dvcc {
        return Ok(mp4_bytes);
    }
    ensure!(
        inserted_dvcc,
        "could not locate `dvh1` video sample entry to attach `dvcC`"
    );

    // If moov sits before mdat (faststart), shift all chunk offsets pointing >= moov_end by +32.
    let delta: i64 = 32;
    if moov_before_mdat {
        shift_chunk_offsets_in_moov_payload(&mut patched_moov_children, moov_end as u64, delta)?;
    }

    let mut out = Vec::with_capacity(mp4_bytes.len() + 32);
    out.extend_from_slice(&mp4_bytes[..moov_start]);
    write_box(&mut out, b"moov", &patched_moov_children);
    out.extend_from_slice(&mp4_bytes[moov_end..]);
    Ok(out)
}

fn write_box(out: &mut Vec<u8>, fourcc: &[u8; 4], payload: &[u8]) {
    let total = (8 + payload.len()) as u32;
    out.extend_from_slice(&total.to_be_bytes());
    out.extend_from_slice(fourcc);
    out.extend_from_slice(payload);
}

fn patch_trak_add_dvcc(trak_payload: &[u8]) -> Result<(Vec<u8>, bool, bool)> {
    let mut out = Vec::with_capacity(trak_payload.len() + 32);
    let mut inserted = false;
    let mut had_dvcc = false;
    let mut pos = 0usize;
    while let Some(b) = read_mp4_box(trak_payload, pos)? {
        if &b.fourcc == b"mdia" && !inserted && !had_dvcc {
            let (new_mdia, did_ins, has_d) = patch_mdia_add_dvcc(b.payload)?;
            inserted = did_ins;
            had_dvcc = has_d;
            if did_ins {
                write_box(&mut out, b"mdia", &new_mdia);
            } else {
                out.extend_from_slice(&trak_payload[b.offset..b.end]);
            }
        } else {
            out.extend_from_slice(&trak_payload[b.offset..b.end]);
        }
        pos = b.end;
    }
    Ok((out, inserted, had_dvcc))
}

fn patch_mdia_add_dvcc(mdia_payload: &[u8]) -> Result<(Vec<u8>, bool, bool)> {
    let is_video = find_child_box(mdia_payload, b"hdlr")?
        .map(|h| h.payload.len() >= 12 && &h.payload[8..12] == b"vide")
        .unwrap_or(false);
    if !is_video {
        return Ok((mdia_payload.to_vec(), false, false));
    }
    let mut out = Vec::with_capacity(mdia_payload.len() + 32);
    let mut inserted = false;
    let mut had_dvcc = false;
    let mut pos = 0usize;
    while let Some(b) = read_mp4_box(mdia_payload, pos)? {
        if &b.fourcc == b"minf" && !inserted && !had_dvcc {
            let (new_minf, did_ins, has_d) = patch_minf_add_dvcc(b.payload)?;
            inserted = did_ins;
            had_dvcc = has_d;
            if did_ins {
                write_box(&mut out, b"minf", &new_minf);
            } else {
                out.extend_from_slice(&mdia_payload[b.offset..b.end]);
            }
        } else {
            out.extend_from_slice(&mdia_payload[b.offset..b.end]);
        }
        pos = b.end;
    }
    Ok((out, inserted, had_dvcc))
}

fn patch_minf_add_dvcc(minf_payload: &[u8]) -> Result<(Vec<u8>, bool, bool)> {
    let mut out = Vec::with_capacity(minf_payload.len() + 32);
    let mut inserted = false;
    let mut had_dvcc = false;
    let mut pos = 0usize;
    while let Some(b) = read_mp4_box(minf_payload, pos)? {
        if &b.fourcc == b"stbl" && !inserted && !had_dvcc {
            let (new_stbl, did_ins, has_d) = patch_stbl_add_dvcc(b.payload)?;
            inserted = did_ins;
            had_dvcc = has_d;
            if did_ins {
                write_box(&mut out, b"stbl", &new_stbl);
            } else {
                out.extend_from_slice(&minf_payload[b.offset..b.end]);
            }
        } else {
            out.extend_from_slice(&minf_payload[b.offset..b.end]);
        }
        pos = b.end;
    }
    Ok((out, inserted, had_dvcc))
}

fn patch_stbl_add_dvcc(stbl_payload: &[u8]) -> Result<(Vec<u8>, bool, bool)> {
    let mut out = Vec::with_capacity(stbl_payload.len() + 32);
    let mut inserted = false;
    let mut had_dvcc = false;
    let mut pos = 0usize;
    while let Some(b) = read_mp4_box(stbl_payload, pos)? {
        if &b.fourcc == b"stsd" && !inserted && !had_dvcc {
            let (new_stsd, did_ins, has_d) = patch_stsd_add_dvcc(b.payload)?;
            inserted = did_ins;
            had_dvcc = has_d;
            if did_ins {
                write_box(&mut out, b"stsd", &new_stsd);
            } else {
                out.extend_from_slice(&stbl_payload[b.offset..b.end]);
            }
        } else {
            out.extend_from_slice(&stbl_payload[b.offset..b.end]);
        }
        pos = b.end;
    }
    Ok((out, inserted, had_dvcc))
}

fn patch_stsd_add_dvcc(stsd_payload: &[u8]) -> Result<(Vec<u8>, bool, bool)> {
    ensure!(stsd_payload.len() >= 16, "truncated stsd");
    let mut out = Vec::with_capacity(stsd_payload.len() + 32);
    out.extend_from_slice(&stsd_payload[..8]);
    let mut inserted = false;
    let mut had_dvcc = false;
    let mut pos = 8usize;
    while let Some(entry) = read_mp4_box(stsd_payload, pos)? {
        if &entry.fourcc == b"dvh1" && !inserted && !had_dvcc {
            ensure!(entry.payload.len() >= 78, "truncated dvh1");
            let mut cpos = 78usize;
            while let Some(child) = read_mp4_box(entry.payload, cpos)? {
                if &child.fourcc == b"dvcC" {
                    had_dvcc = true;
                    break;
                }
                cpos = child.end;
            }
            if had_dvcc {
                out.extend_from_slice(&stsd_payload[entry.offset..entry.end]);
            } else {
                let mut new_entry_payload = Vec::with_capacity(entry.payload.len() + 32);
                new_entry_payload.extend_from_slice(entry.payload);
                // Profile 5, Level 1 (1280x720@24fps), bl_signal_compatibility_id = 0
                new_entry_payload.extend_from_slice(&build_dvcc_box(5, 1, 0));
                write_box(&mut out, b"dvh1", &new_entry_payload);
                inserted = true;
            }
        } else {
            out.extend_from_slice(&stsd_payload[entry.offset..entry.end]);
        }
        pos = entry.end;
    }
    Ok((out, inserted, had_dvcc))
}

fn shift_chunk_offsets_in_moov_payload(
    moov_payload: &mut [u8],
    threshold: u64,
    delta: i64,
) -> Result<()> {
    fn walk_container(buf: &mut [u8], threshold: u64, delta: i64) -> Result<()> {
        let mut pos = 0usize;
        while pos + 8 <= buf.len() {
            let size32 =
                u32::from_be_bytes([buf[pos], buf[pos + 1], buf[pos + 2], buf[pos + 3]]) as usize;
            ensure!(
                size32 >= 8 && pos + size32 <= buf.len(),
                "invalid box in moov"
            );
            let fourcc = [buf[pos + 4], buf[pos + 5], buf[pos + 6], buf[pos + 7]];
            let payload = &mut buf[pos + 8..pos + size32];
            match &fourcc {
                b"trak" | b"mdia" | b"minf" | b"stbl" => {
                    walk_container(payload, threshold, delta)?;
                }
                b"stco" => {
                    ensure!(payload.len() >= 8, "truncated stco");
                    let count = u32::from_be_bytes(payload[4..8].try_into()?) as usize;
                    ensure!(payload.len() >= 8 + count * 4, "truncated stco entries");
                    for i in 0..count {
                        let off = 8 + i * 4;
                        let val = u32::from_be_bytes(payload[off..off + 4].try_into()?) as u64;
                        if val >= threshold {
                            let updated = (val as i64 + delta) as u32;
                            payload[off..off + 4].copy_from_slice(&updated.to_be_bytes());
                        }
                    }
                }
                b"co64" => {
                    ensure!(payload.len() >= 8, "truncated co64");
                    let count = u32::from_be_bytes(payload[4..8].try_into()?) as usize;
                    ensure!(payload.len() >= 8 + count * 8, "truncated co64 entries");
                    for i in 0..count {
                        let off = 8 + i * 8;
                        let val = u64::from_be_bytes(payload[off..off + 8].try_into()?);
                        if val >= threshold {
                            let updated = (val as i64 + delta) as u64;
                            payload[off..off + 8].copy_from_slice(&updated.to_be_bytes());
                        }
                    }
                }
                _ => {}
            }
            pos += size32;
        }
        Ok(())
    }

    walk_container(moov_payload, threshold, delta)
}

fn mux_dovi_p5_mp4(
    tools: &ExternalToolEnv,
    hevc_with_rpu_path: &Path,
    mp4_out_path: &Path,
) -> Result<&'static str> {
    let hevc_arg = tools.to_tool_path(hevc_with_rpu_path)?;
    let mp4_arg = tools.to_tool_path(mp4_out_path)?;

    if let Some(mp4box) = &tools.mp4box_bin {
        let args = vec![
            "-add".to_string(),
            format!("{hevc_arg}:fps={FPS}:dv-profile=5"),
            "-brand".to_string(),
            "mp42".to_string(),
            "-ab".to_string(),
            "dby1".to_string(),
            "-inter".to_string(),
            "500".to_string(),
            "-new".to_string(),
            mp4_arg,
        ];
        tools
            .run_checked(mp4box, &args)
            .context("MP4Box DoVi P5 mux failed")?;
        Ok("MP4Box")
    } else {
        // FFmpeg faststart ISOBMFF mux (`dvh1` + `hvcC`), followed by spec-compliant
        // 24-byte `dvcC` record attachment if FFmpeg's raw-HEVC demuxer omitted it.
        let args = vec![
            "-y".to_string(),
            "-hide_banner".to_string(),
            "-loglevel".to_string(),
            "error".to_string(),
            "-r".to_string(),
            FPS.to_string(),
            "-f".to_string(),
            "hevc".to_string(),
            "-i".to_string(),
            hevc_arg,
            "-c:v".to_string(),
            "copy".to_string(),
            "-tag:v".to_string(),
            "dvh1".to_string(),
            "-strict".to_string(),
            "unofficial".to_string(),
            "-movflags".to_string(),
            "+faststart".to_string(),
            "-brand".to_string(),
            "mp42".to_string(),
            mp4_arg,
        ];
        tools
            .run_checked(&tools.ffmpeg_bin, &args)
            .context("ffmpeg DoVi P5 dvh1 MP4 mux failed")?;
        let raw = fs::read(mp4_out_path)?;
        let patched = ensure_dvcc_box_in_mp4(raw)?;
        fs::write(mp4_out_path, patched)?;
        Ok("ffmpeg + ISO BMFF dvcC (dvh1 + faststart)")
    }
}

// ---------------------------------------------------------------------------
// Stage 1 & 2 Verification: Full ISO BMFF Parser + MIT `dolby_vision` RPU Audit
// ---------------------------------------------------------------------------

#[derive(Debug)]
struct Mp4Box<'a> {
    fourcc: [u8; 4],
    offset: usize,
    payload: &'a [u8],
    end: usize,
}

fn read_mp4_box(buf: &[u8], pos: usize) -> Result<Option<Mp4Box<'_>>> {
    if pos >= buf.len() {
        return Ok(None);
    }
    ensure!(
        pos + 8 <= buf.len(),
        "truncated MP4 box header at offset {pos}"
    );
    let size32 = u32::from_be_bytes([buf[pos], buf[pos + 1], buf[pos + 2], buf[pos + 3]]) as u64;
    let fourcc = [buf[pos + 4], buf[pos + 5], buf[pos + 6], buf[pos + 7]];
    let (hdr_len, total_size) = match size32 {
        0 => (8usize, buf.len() - pos),
        1 => {
            ensure!(
                pos + 16 <= buf.len(),
                "truncated 64-bit MP4 box size at offset {pos}"
            );
            let size64 = u64::from_be_bytes([
                buf[pos + 8],
                buf[pos + 9],
                buf[pos + 10],
                buf[pos + 11],
                buf[pos + 12],
                buf[pos + 13],
                buf[pos + 14],
                buf[pos + 15],
            ]);
            (16usize, usize::try_from(size64)?)
        }
        n if n >= 8 => (8usize, n as usize),
        n => bail!("invalid MP4 box size {n} at offset {pos}"),
    };
    let end = pos
        .checked_add(total_size)
        .ok_or_else(|| anyhow!("MP4 box size overflow at offset {pos}"))?;
    ensure!(
        end <= buf.len() && end >= pos + hdr_len,
        "MP4 box {:?} bounds [{pos}..{end}] exceed buffer len {}",
        std::str::from_utf8(&fourcc).unwrap_or("????"),
        buf.len()
    );
    Ok(Some(Mp4Box {
        fourcc,
        offset: pos,
        payload: &buf[pos + hdr_len..end],
        end,
    }))
}

fn find_child_box<'a>(parent: &'a [u8], target: &[u8; 4]) -> Result<Option<Mp4Box<'a>>> {
    let mut pos = 0usize;
    while let Some(b) = read_mp4_box(parent, pos)? {
        if &b.fourcc == target {
            return Ok(Some(b));
        }
        pos = b.end;
    }
    Ok(None)
}

#[derive(Debug, Clone, Copy)]
struct ParsedDvcc {
    major: u8,
    minor: u8,
    profile: u8,
    level: u8,
    rpu_present: bool,
    el_present: bool,
    bl_present: bool,
    compat_id: u8,
}

fn parse_dvcc(payload: &[u8]) -> Result<ParsedDvcc> {
    ensure!(
        payload.len() == 24,
        "expected 24-byte dvcC payload, got {} bytes",
        payload.len()
    );
    let b2 = payload[2];
    let b3 = payload[3];
    let b4 = payload[4];
    Ok(ParsedDvcc {
        major: payload[0],
        minor: payload[1],
        profile: b2 >> 1,
        level: ((b2 & 0x01) << 5) | (b3 >> 3),
        rpu_present: (b3 & 0x04) != 0,
        el_present: (b3 & 0x02) != 0,
        bl_present: (b3 & 0x01) != 0,
        compat_id: b4 >> 4,
    })
}

#[derive(Debug, Clone, Copy)]
struct ParsedHvcc {
    general_profile_idc: u8,
    bit_depth_luma: u8,
    bit_depth_chroma: u8,
    nal_length_size: usize,
    num_arrays: u8,
}

fn parse_hvcc(payload: &[u8]) -> Result<ParsedHvcc> {
    ensure!(
        payload.len() >= 23,
        "hvcC payload too short ({} bytes)",
        payload.len()
    );
    ensure!(
        payload[0] == 1,
        "expected hvcC configurationVersion == 1, got {}",
        payload[0]
    );
    let general_profile_idc = payload[1] & 0x1F;
    let bit_depth_luma = (payload[17] & 0x07) + 8;
    let bit_depth_chroma = (payload[18] & 0x07) + 8;
    let nal_length_size = ((payload[21] & 0x03) + 1) as usize;
    let num_arrays = payload[22];
    Ok(ParsedHvcc {
        general_profile_idc,
        bit_depth_luma,
        bit_depth_chroma,
        nal_length_size,
        num_arrays,
    })
}

fn parse_mvhd_duration_ms(payload: &[u8]) -> Result<u64> {
    ensure!(!payload.is_empty(), "empty mvhd");
    let version = payload[0];
    let (timescale, duration) = if version == 1 {
        ensure!(payload.len() >= 32, "truncated mvhd v1");
        let ts = u32::from_be_bytes(payload[20..24].try_into()?) as u64;
        let dur = u64::from_be_bytes(payload[24..32].try_into()?);
        (ts, dur)
    } else {
        ensure!(payload.len() >= 20, "truncated mvhd v0");
        let ts = u32::from_be_bytes(payload[12..16].try_into()?) as u64;
        let dur = u32::from_be_bytes(payload[16..20].try_into()?) as u64;
        (ts, dur)
    };
    ensure!(timescale > 0, "mvhd timescale is 0");
    Ok(((u128::from(duration) * 1000) / u128::from(timescale)) as u64)
}

fn parse_sample_table_offsets(stbl: &[u8]) -> Result<Vec<(usize, usize)>> {
    // 1. stsz (sample sizes)
    let stsz = find_child_box(stbl, b"stsz")?
        .ok_or_else(|| anyhow!("missing stsz box"))?
        .payload;
    ensure!(stsz.len() >= 12, "truncated stsz");
    let default_size = u32::from_be_bytes(stsz[4..8].try_into()?) as usize;
    let sample_count = u32::from_be_bytes(stsz[8..12].try_into()?) as usize;
    let mut sample_sizes = Vec::with_capacity(sample_count);
    if default_size != 0 {
        sample_sizes.resize(sample_count, default_size);
    } else {
        ensure!(
            stsz.len() >= 12 + sample_count * 4,
            "truncated stsz sample size array"
        );
        for i in 0..sample_count {
            let off = 12 + i * 4;
            let sz = u32::from_be_bytes(stsz[off..off + 4].try_into()?) as usize;
            sample_sizes.push(sz);
        }
    }

    // 2. stco / co64 (chunk offsets)
    let mut chunk_offsets: Vec<u64> = Vec::new();
    if let Some(stco) = find_child_box(stbl, b"stco")? {
        let p = stco.payload;
        ensure!(p.len() >= 8, "truncated stco");
        let count = u32::from_be_bytes(p[4..8].try_into()?) as usize;
        ensure!(p.len() >= 8 + count * 4, "truncated stco entries");
        for i in 0..count {
            let off = 8 + i * 4;
            chunk_offsets.push(u32::from_be_bytes(p[off..off + 4].try_into()?) as u64);
        }
    } else if let Some(co64) = find_child_box(stbl, b"co64")? {
        let p = co64.payload;
        ensure!(p.len() >= 8, "truncated co64");
        let count = u32::from_be_bytes(p[4..8].try_into()?) as usize;
        ensure!(p.len() >= 8 + count * 8, "truncated co64 entries");
        for i in 0..count {
            let off = 8 + i * 8;
            chunk_offsets.push(u64::from_be_bytes(p[off..off + 8].try_into()?));
        }
    } else {
        bail!("missing stco / co64 box");
    }

    // 3. stsc (sample-to-chunk runs)
    let stsc = find_child_box(stbl, b"stsc")?
        .ok_or_else(|| anyhow!("missing stsc box"))?
        .payload;
    ensure!(stsc.len() >= 8, "truncated stsc");
    let run_count = u32::from_be_bytes(stsc[4..8].try_into()?) as usize;
    ensure!(stsc.len() >= 8 + run_count * 12, "truncated stsc entries");
    let mut runs: Vec<(usize, usize)> = Vec::with_capacity(run_count);
    for i in 0..run_count {
        let off = 8 + i * 12;
        let first_chunk = u32::from_be_bytes(stsc[off..off + 4].try_into()?) as usize;
        let samples_per_chunk = u32::from_be_bytes(stsc[off + 4..off + 8].try_into()?) as usize;
        ensure!(first_chunk >= 1, "invalid stsc first_chunk=0");
        runs.push((first_chunk, samples_per_chunk));
    }

    let mut samples = Vec::with_capacity(sample_count);
    let mut sample_idx = 0usize;
    for (chunk_zero_idx, &chunk_off) in chunk_offsets.iter().enumerate() {
        let chunk_one_idx = chunk_zero_idx + 1;
        let mut spc = runs.first().map(|r| r.1).unwrap_or(0);
        for &(fc, count) in &runs {
            if chunk_one_idx >= fc {
                spc = count;
            } else {
                break;
            }
        }
        let mut cur_off = usize::try_from(chunk_off)?;
        for _ in 0..spc {
            if sample_idx >= sample_sizes.len() {
                break;
            }
            let sz = sample_sizes[sample_idx];
            samples.push((cur_off, sz));
            cur_off = cur_off
                .checked_add(sz)
                .ok_or_else(|| anyhow!("sample offset overflow"))?;
            sample_idx += 1;
        }
    }

    ensure!(
        samples.len() == sample_count,
        "resolved {} sample spans from stsc/stco, expected {sample_count}",
        samples.len()
    );
    Ok(samples)
}

fn verify_mp4(mp4_path: &Path, max_bytes: usize, expected_frames: Option<usize>) -> Result<()> {
    let data = fs::read(mp4_path).with_context(|| format!("read {}", mp4_path.display()))?;
    ensure!(
        data.len() <= max_bytes,
        "MP4 size {} bytes exceeds limit {} bytes",
        data.len(),
        max_bytes
    );

    // Check top-level box order (faststart: ftyp + moov before mdat)
    let mut ftyp_off: Option<usize> = None;
    let mut moov_box: Option<Mp4Box<'_>> = None;
    let mut mdat_off: Option<usize> = None;

    let mut pos = 0usize;
    while let Some(b) = read_mp4_box(&data, pos)? {
        let next_pos = b.end;
        match &b.fourcc {
            b"ftyp" if ftyp_off.is_none() => ftyp_off = Some(b.offset),
            b"moov" if moov_box.is_none() => moov_box = Some(b),
            b"mdat" if mdat_off.is_none() => mdat_off = Some(b.offset),
            _ => {}
        }
        pos = next_pos;
    }

    let ftyp_pos = ftyp_off.ok_or_else(|| anyhow!("missing ftyp box"))?;
    let moov = moov_box.ok_or_else(|| anyhow!("missing moov box"))?;
    let mdat_pos = mdat_off.ok_or_else(|| anyhow!("missing mdat box"))?;
    ensure!(
        ftyp_pos == 0,
        "expected ftyp at offset 0, found at {ftyp_pos}"
    );
    ensure!(
        moov.offset < mdat_pos,
        "MP4 is NOT faststart: moov@{} >= mdat@{}",
        moov.offset,
        mdat_pos
    );

    let mvhd = find_child_box(moov.payload, b"mvhd")?.ok_or_else(|| anyhow!("missing mvhd box"))?;
    let duration_ms = parse_mvhd_duration_ms(mvhd.payload)?;

    // Locate video trak
    let mut video_stbl: Option<&[u8]> = None;
    let mut tpos = 0usize;
    while let Some(b) = read_mp4_box(moov.payload, tpos)? {
        if &b.fourcc == b"trak" {
            if let Some(mdia) = find_child_box(b.payload, b"mdia")? {
                if let Some(hdlr) = find_child_box(mdia.payload, b"hdlr")? {
                    if hdlr.payload.len() >= 12 && &hdlr.payload[8..12] == b"vide" {
                        let minf = find_child_box(mdia.payload, b"minf")?
                            .ok_or_else(|| anyhow!("video trak missing minf"))?;
                        let stbl = find_child_box(minf.payload, b"stbl")?
                            .ok_or_else(|| anyhow!("video trak missing stbl"))?;
                        video_stbl = Some(stbl.payload);
                        break;
                    }
                }
            }
        }
        tpos = b.end;
    }

    let stbl = video_stbl.ok_or_else(|| anyhow!("no video track found in moov"))?;
    let stsd = find_child_box(stbl, b"stsd")?
        .ok_or_else(|| anyhow!("missing stsd box"))?
        .payload;
    ensure!(stsd.len() >= 16, "truncated stsd");
    let entry = read_mp4_box(stsd, 8)?.ok_or_else(|| anyhow!("empty stsd entry list"))?;
    let entry_fourcc = std::str::from_utf8(&entry.fourcc).unwrap_or("????");
    ensure!(
        &entry.fourcc == b"dvh1",
        "expected stsd sample entry FourCC `dvh1`, got `{entry_fourcc}`"
    );
    ensure!(
        entry.payload.len() >= 78,
        "truncated VisualSampleEntry ({} bytes)",
        entry.payload.len()
    );
    let coded_w = u16::from_be_bytes(entry.payload[24..26].try_into()?) as usize;
    let coded_h = u16::from_be_bytes(entry.payload[26..28].try_into()?) as usize;
    ensure!(
        coded_w == WIDTH && coded_h == HEIGHT,
        "expected {WIDTH}x{HEIGHT}, got {coded_w}x{coded_h}"
    );

    let mut hvcc: Option<ParsedHvcc> = None;
    let mut dvcc: Option<ParsedDvcc> = None;
    let mut cpos = 78usize;
    while let Some(child) = read_mp4_box(entry.payload, cpos)? {
        match &child.fourcc {
            b"hvcC" => hvcc = Some(parse_hvcc(child.payload)?),
            b"dvcC" => dvcc = Some(parse_dvcc(child.payload)?),
            _ => {}
        }
        cpos = child.end;
    }

    let hvcc = hvcc.ok_or_else(|| anyhow!("missing hvcC box inside dvh1"))?;
    ensure!(
        hvcc.general_profile_idc == 2,
        "expected HEVC Main 10 (general_profile_idc == 2), got {}",
        hvcc.general_profile_idc
    );
    ensure!(
        hvcc.bit_depth_luma == 10 && hvcc.bit_depth_chroma == 10,
        "expected 10-bit luma & chroma in hvcC, got {}/{}",
        hvcc.bit_depth_luma,
        hvcc.bit_depth_chroma
    );

    let dvcc = dvcc.ok_or_else(|| anyhow!("missing dvcC box inside dvh1"))?;
    ensure!(
        dvcc.major == 1 && dvcc.minor == 0,
        "expected dvcC version 1.0, got {}.{}",
        dvcc.major,
        dvcc.minor
    );
    ensure!(
        dvcc.profile == 5,
        "expected dvcC dv_profile == 5, got {}",
        dvcc.profile
    );
    ensure!(
        (1..=3).contains(&dvcc.level),
        "expected dvcC dv_level in 1..=3 for 720p24, got {}",
        dvcc.level
    );
    ensure!(
        dvcc.rpu_present && !dvcc.el_present && dvcc.bl_present,
        "expected dvcC flags rpu=1, el=0, bl=1, got rpu={}, el={}, bl={}",
        dvcc.rpu_present,
        dvcc.el_present,
        dvcc.bl_present
    );
    ensure!(
        dvcc.compat_id == 0,
        "expected dvcC bl_signal_compatibility_id == 0, got {}",
        dvcc.compat_id
    );

    // Extract & verify EVERY UNSPEC62 RPU across ALL samples in `mdat`
    let samples = parse_sample_table_offsets(stbl)?;
    if let Some(exp) = expected_frames {
        ensure!(
            samples.len() == exp,
            "expected {exp} video samples, got {}",
            samples.len()
        );
    }

    let mut total_rpus = 0usize;
    let mut rpu_errors = 0usize;
    let mut first_l1: Option<(u16, u16, u16)> = None;

    for (sample_idx, &(off, sz)) in samples.iter().enumerate() {
        ensure!(
            off + sz <= data.len(),
            "sample {sample_idx} span [{off}..{}] exceeds file len {}",
            off + sz,
            data.len()
        );
        let sample = &data[off..off + sz];
        let mut cursor = 0usize;
        let mut sample_rpus = 0usize;

        while cursor < sample.len() {
            ensure!(
                cursor + hvcc.nal_length_size <= sample.len(),
                "sample {sample_idx}: truncated NAL length prefix at +{cursor}"
            );
            let mut nalu_len = 0usize;
            for &b in &sample[cursor..cursor + hvcc.nal_length_size] {
                nalu_len = (nalu_len << 8) | (b as usize);
            }
            cursor += hvcc.nal_length_size;
            ensure!(
                cursor + nalu_len <= sample.len(),
                "sample {sample_idx}: NALU length {nalu_len} exceeds remaining {} bytes",
                sample.len() - cursor
            );
            let nalu = &sample[cursor..cursor + nalu_len];
            cursor += nalu_len;

            if hevc_nal_type(nalu) == Some(62) {
                sample_rpus += 1;
                total_rpus += 1;
                match DoviRpu::parse_unspec62_nalu(nalu) {
                    Ok(rpu) => {
                        ensure!(
                            rpu.dovi_profile == 5,
                            "sample {sample_idx}: RPU guessed_profile={}, expected 5",
                            rpu.dovi_profile
                        );
                        ensure!(
                            rpu.header.vdr_rpu_profile == 0,
                            "sample {sample_idx}: vdr_rpu_profile={}, expected 0",
                            rpu.header.vdr_rpu_profile
                        );
                        ensure!(
                            rpu.header.bl_video_full_range_flag,
                            "sample {sample_idx}: bl_video_full_range_flag must be true"
                        );
                        ensure!(
                            rpu.header.disable_residual_flag,
                            "sample {sample_idx}: disable_residual_flag must be true"
                        );
                        let dm = rpu
                            .vdr_dm_data
                            .as_ref()
                            .ok_or_else(|| anyhow!("sample {sample_idx}: missing vdr_dm_data"))?;
                        ensure!(
                            dm.signal_color_space == 2,
                            "sample {sample_idx}: signal_color_space={}, expected 2 (IPT)",
                            dm.signal_color_space
                        );
                        ensure!(
                            dm.signal_full_range_flag == 1,
                            "sample {sample_idx}: signal_full_range_flag={}, expected 1",
                            dm.signal_full_range_flag
                        );
                        if first_l1.is_none() {
                            if let Some(ExtMetadataBlock::Level1(l1)) = dm.get_block(1) {
                                first_l1 = Some((l1.min_pq, l1.max_pq, l1.avg_pq));
                            }
                        }
                    }
                    Err(err) => {
                        rpu_errors += 1;
                        eprintln!("ERROR: sample {sample_idx}: UNSPEC62 parse failed: {err:#}");
                    }
                }
            }
        }

        ensure!(
            sample_rpus == 1,
            "sample {sample_idx}: expected exactly 1 UNSPEC62 RPU NALU, found {sample_rpus}"
        );
    }

    ensure!(
        rpu_errors == 0 && total_rpus == samples.len(),
        "RPU verification failed: {rpu_errors} errors across {total_rpus}/{} samples",
        samples.len()
    );

    println!(
        "PASS: Verified Dolby Vision Profile 5 MP4: {}",
        mp4_path.display()
    );
    println!(
        "  Size:       {} bytes ({:.2} KiB <= {:.2} KiB limit)",
        data.len(),
        data.len() as f64 / 1024.0,
        max_bytes as f64 / 1024.0
    );
    println!(
        "  Container:  faststart=true (ftyp@{ftyp_pos}, moov@{}, mdat@{mdat_pos}), duration={duration_ms} ms",
        moov.offset
    );
    println!(
        "  Video:      {entry_fourcc} {coded_w}x{coded_h}, {} samples, hvcC(profile_idc={} Main10, {}-bit/{}-bit, nalLen={}B, arrays={})",
        samples.len(),
        hvcc.general_profile_idc,
        hvcc.bit_depth_luma,
        hvcc.bit_depth_chroma,
        hvcc.nal_length_size,
        hvcc.num_arrays
    );
    println!(
        "  dvcC:       v{}.{}, profile={}, level={}, rpu={}, el={}, bl={}, compat_id={}",
        dvcc.major,
        dvcc.minor,
        dvcc.profile,
        dvcc.level,
        dvcc.rpu_present as u8,
        dvcc.el_present as u8,
        dvcc.bl_present as u8,
        dvcc.compat_id
    );
    println!(
        "  UNSPEC62:   {total_rpus}/{} parsed cleanly via MIT dolby_vision (guessed_profile=5, 0 CRC/syntax errors, L1={:?})",
        samples.len(),
        first_l1
    );

    Ok(())
}

// ---------------------------------------------------------------------------
// CLI Commands
// ---------------------------------------------------------------------------

fn print_swatches() {
    println!("Dolby Vision Profile 5 Calibrated Color Card ({WIDTH}x{HEIGHT} @ {FPS}fps, {NUM_FRAMES} frames, 203 nits diffuse white):");
    println!(
        "{:<3} {:<18} {:<9} {:<17} {:<9} {:<12} {:<20} {:<17}",
        "#",
        "Swatch",
        "Target",
        "IPTPQc2 10-bit",
        "RT sRGB",
        "Unreshaped",
        "Pixel Rect",
        "Center [x, y]"
    );
    for s in &SWATCHES {
        let yuv = srgb_to_ipt_pq_c2_10bit(s.srgb);
        let rt = ipt_pq_c2_10bit_to_srgb_forward(yuv);
        let bad = ipt_pq_c2_10bit_unreshaped_bt709(yuv);
        let (x0, y0, x1, y1) = s.rect();
        let (nx, ny) = s.center_norm();
        println!(
            "{:<3} {:<18} {:<9} [{:>4},{:>4},{:>4}]  #{:02X}{:02X}{:02X}   #{:02X}{:02X}{:02X}      [{:>4}..{:<4},{:>3}..{:<3}] [{:.4}, {:.4}]",
            s.index,
            s.name,
            s.hex(),
            yuv[0],
            yuv[1],
            yuv[2],
            rt[0],
            rt[1],
            rt[2],
            bad[0],
            bad[1],
            bad[2],
            x0,
            x1,
            y0,
            y1,
            nx,
            ny
        );
    }
}

fn generate_asset(
    out_mp4: &Path,
    encoder: EncoderChoice,
    wsl_distro: Option<String>,
    kvazaar_bin: Option<String>,
    keep_temp: bool,
) -> Result<()> {
    if let Some(parent) = out_mp4.parent() {
        if !parent.as_os_str().is_empty() {
            fs::create_dir_all(parent)
                .with_context(|| format!("create output dir {}", parent.display()))?;
        }
    }

    let tools = ExternalToolEnv::detect(wsl_distro, kvazaar_bin)?;
    let tmp_dir = env::temp_dir().join(format!("dovi_p5_card_gen_{}", std::process::id()));
    let _ = fs::remove_dir_all(&tmp_dir);
    fs::create_dir_all(&tmp_dir)?;

    let result = (|| -> Result<()> {
        let yuv_path = tmp_dir.join("card_1280x720_p10.yuv");
        let raw_hevc_path = tmp_dir.join("card_bl.hevc");
        let rpu_hevc_path = tmp_dir.join("card_bl_rpu.hevc");

        println!("1/5 Rendering {NUM_FRAMES}x {WIDTH}x{HEIGHT} 10-bit IPTPQc2 frames...");
        write_yuv420p10le_sequence(&yuv_path)?;

        println!("2/5 Encoding HEVC Main 10 bitstream...");
        let enc_label = encode_hevc_main10(&tools, encoder, &yuv_path, &raw_hevc_path)?;
        let raw_hevc = fs::read(&raw_hevc_path)?;
        println!(
            "    Encoder: {enc_label} ({} bytes Annex-B)",
            raw_hevc.len()
        );

        println!("3/5 Generating {NUM_FRAMES} Profile 5 UNSPEC62 RPUs via MIT dolby_vision...");
        let rpu_nalus = build_profile5_rpus(NUM_FRAMES)?;
        let hevc_with_rpu = inject_unspec62_into_annex_b(&raw_hevc, &rpu_nalus)?;
        fs::write(&rpu_hevc_path, &hevc_with_rpu)?;
        println!(
            "    Injected {} RPUs ({} bytes total Annex-B)",
            rpu_nalus.len(),
            hevc_with_rpu.len()
        );

        println!("4/5 Muxing faststart dvh1/hvcC/dvcC MP4...");
        let mux_label = mux_dovi_p5_mp4(&tools, &rpu_hevc_path, out_mp4)?;
        println!("    Muxer:   {mux_label}");

        println!("5/5 Running built-in container + UNSPEC62 verification...");
        verify_mp4(out_mp4, DEFAULT_MAX_BYTES, Some(NUM_FRAMES))?;
        Ok(())
    })();

    if !keep_temp {
        let _ = fs::remove_dir_all(&tmp_dir);
    } else {
        println!("Kept temp artifacts in {}", tmp_dir.display());
    }

    result
}

fn usage() {
    eprintln!(
        "Usage:\n  \
         dovi-p5-card-gen --generate <output.mp4> [--encoder auto|kvazaar|ffmpeg] [--wsl-distro <name>] [--kvazaar-bin <path>] [--keep-temp]\n  \
         dovi-p5-card-gen --verify <input.mp4> [--max-bytes 51200] [--expected-frames 48]\n  \
         dovi-p5-card-gen --print-swatches"
    );
}

fn main() -> Result<()> {
    let args: Vec<String> = env::args().skip(1).collect();
    if args.is_empty() {
        usage();
        bail!("missing command flag");
    }

    let mut generate_path: Option<PathBuf> = None;
    let mut verify_path: Option<PathBuf> = None;
    let mut do_print_swatches = false;
    let mut encoder = EncoderChoice::Auto;
    let mut wsl_distro: Option<String> = None;
    let mut kvazaar_bin: Option<String> = None;
    let mut keep_temp = false;
    let mut max_bytes = DEFAULT_MAX_BYTES;
    let mut expected_frames: Option<usize> = Some(NUM_FRAMES);

    let mut i = 0usize;
    while i < args.len() {
        match args[i].as_str() {
            "--generate" => {
                i += 1;
                generate_path = Some(PathBuf::from(
                    args.get(i)
                        .ok_or_else(|| anyhow!("--generate requires a path"))?,
                ));
            }
            "--verify" => {
                i += 1;
                verify_path = Some(PathBuf::from(
                    args.get(i)
                        .ok_or_else(|| anyhow!("--verify requires a path"))?,
                ));
            }
            "--print-swatches" => do_print_swatches = true,
            "--encoder" => {
                i += 1;
                encoder = match args
                    .get(i)
                    .ok_or_else(|| anyhow!("--encoder requires auto|kvazaar|ffmpeg"))?
                    .as_str()
                {
                    "auto" => EncoderChoice::Auto,
                    "kvazaar" => EncoderChoice::Kvazaar,
                    "ffmpeg" => EncoderChoice::Ffmpeg,
                    other => bail!("unsupported --encoder `{other}`"),
                };
            }
            "--wsl-distro" => {
                i += 1;
                wsl_distro = Some(
                    args.get(i)
                        .ok_or_else(|| anyhow!("--wsl-distro requires a name"))?
                        .clone(),
                );
            }
            "--kvazaar-bin" => {
                i += 1;
                kvazaar_bin = Some(
                    args.get(i)
                        .ok_or_else(|| anyhow!("--kvazaar-bin requires a path"))?
                        .clone(),
                );
            }
            "--max-bytes" => {
                i += 1;
                max_bytes = args
                    .get(i)
                    .ok_or_else(|| anyhow!("--max-bytes requires a number"))?
                    .parse()?;
            }
            "--expected-frames" => {
                i += 1;
                let n: usize = args
                    .get(i)
                    .ok_or_else(|| anyhow!("--expected-frames requires a number"))?
                    .parse()?;
                expected_frames = (n > 0).then_some(n);
            }
            "--keep-temp" => keep_temp = true,
            "-h" | "--help" => {
                usage();
                return Ok(());
            }
            other => {
                usage();
                bail!("unknown argument: {other}");
            }
        }
        i += 1;
    }

    if do_print_swatches {
        print_swatches();
    }
    if let Some(out) = generate_path {
        generate_asset(&out, encoder, wsl_distro, kvazaar_bin, keep_temp)?;
    }
    if let Some(inp) = verify_path {
        verify_mp4(&inp, max_bytes, expected_frames)?;
    }
    if !do_print_swatches && args.iter().all(|a| a != "--generate" && a != "--verify") {
        usage();
        bail!("specify --generate, --verify, or --print-swatches");
    }

    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn swatch_iptpqc2_roundtrip_is_accurate_within_1_lsb() {
        for s in &SWATCHES {
            let yuv10 = srgb_to_ipt_pq_c2_10bit(s.srgb);
            let rt = ipt_pq_c2_10bit_to_srgb_forward(yuv10);
            for (c, (&target_c, &rt_c)) in s.srgb.iter().zip(rt.iter()).enumerate() {
                let diff = (target_c as i32 - rt_c as i32).abs();
                assert!(
                    diff <= 1,
                    "swatch {} ch {c}: target={}, rt={}, diff={diff}",
                    s.name,
                    target_c,
                    rt_c
                );
            }
        }
    }

    #[test]
    fn unreshaped_iptpqc2_exhibits_expected_purple_green_cast() {
        // Cinema Red (#E53935) -> unreshaped shows strong blue/magenta shift (B > R/2, huge ΔB)
        let red_bad = ipt_pq_c2_10bit_unreshaped_bt709(srgb_to_ipt_pq_c2_10bit(SWATCHES[2].srgb));
        assert!(
            red_bad[2] > red_bad[0] && red_bad[2] > 150,
            "expected magenta/purple shift on unreshaped Cinema Red, got {:?}",
            red_bad
        );
        // Cobalt Blue (#1E88E5) -> unreshaped shifts toward green (G > B)
        let blue_bad = ipt_pq_c2_10bit_unreshaped_bt709(srgb_to_ipt_pq_c2_10bit(SWATCHES[4].srgb));
        assert!(
            blue_bad[1] > blue_bad[2] + 20,
            "expected green shift on unreshaped Cobalt Blue, got {:?}",
            blue_bad
        );
        // Warm Skin (#E09A6C) -> unreshaped shifts toward violet (B > G)
        let skin_bad = ipt_pq_c2_10bit_unreshaped_bt709(srgb_to_ipt_pq_c2_10bit(SWATCHES[5].srgb));
        assert!(
            skin_bad[2] > skin_bad[1] + 20,
            "expected violet/purple shift on unreshaped Warm Skin, got {:?}",
            skin_bad
        );
    }

    #[test]
    fn profile5_rpu_generation_and_unspec62_roundtrip() {
        let nalus = build_profile5_rpus(4).expect("build 4 profile 5 RPUs");
        assert_eq!(nalus.len(), 4);
        for (i, nalu) in nalus.iter().enumerate() {
            assert_eq!(nalu[0], 0x7C, "NAL header byte 0 must be UNSPEC62 (0x7C)");
            assert_eq!(nalu[1], 0x01, "NAL header byte 1 must be 0x01");
            let rpu = DoviRpu::parse_unspec62_nalu(nalu).expect("valid RPU");
            assert_eq!(rpu.dovi_profile, 5, "frame {i} profile");
            assert_eq!(rpu.header.vdr_rpu_profile, 0);
            assert!(rpu.header.bl_video_full_range_flag);
            assert!(rpu.header.disable_residual_flag);
            let dm = rpu.vdr_dm_data.expect("vdr_dm_data");
            assert_eq!(dm.signal_color_space, 2);
            assert_eq!(dm.signal_full_range_flag, 1);
            assert_eq!(dm.ycc_to_rgb_coef0, 8192);
            assert_eq!(dm.ycc_to_rgb_offset1, 134_217_728);
            assert_eq!(dm.rgb_to_lms_coef0, 17081);
        }
    }

    #[test]
    fn annex_b_injection_places_one_unspec62_per_access_unit() {
        // Minimal synthetic Annex-B with 2 AUs: [VPS, SPS, PPS, IDR_slice] + [TRAIL_slice]
        let mut bs = Vec::new();
        for nalu in [
            &[32u8 << 1, 1, 0xAA][..],       // VPS
            &[33u8 << 1, 1, 0xBB][..],       // SPS
            &[34u8 << 1, 1, 0xCC][..],       // PPS
            &[19u8 << 1, 1, 0x80, 0x01][..], // IDR_W_RADL (first_slice_segment_in_pic_flag=1)
            &[1u8 << 1, 1, 0x80, 0x02][..],  // TRAIL_R (first_slice_segment_in_pic_flag=1)
        ] {
            bs.extend_from_slice(&[0, 0, 0, 1]);
            bs.extend_from_slice(nalu);
        }
        let rpus = build_profile5_rpus(2).expect("build 2 RPUs");
        let injected = inject_unspec62_into_annex_b(&bs, &rpus).expect("inject");
        let nalus = parse_annex_b_nalus(&injected);
        let types: Vec<u8> = nalus.iter().filter_map(|n| hevc_nal_type(n)).collect();
        assert_eq!(types, vec![32, 33, 34, 19, 62, 1, 62]);
    }

    #[test]
    fn dvcc_box_builder_and_mp4_patcher_update_faststart_offsets() {
        let dvcc = build_dvcc_box(5, 1, 0);
        assert_eq!(&dvcc[4..8], b"dvcC");
        let parsed = parse_dvcc(&dvcc[8..]).expect("valid 24B dvcC");
        assert_eq!(parsed.major, 1);
        assert_eq!(parsed.minor, 0);
        assert_eq!(parsed.profile, 5);
        assert_eq!(parsed.level, 1);
        assert!(parsed.rpu_present);
        assert!(!parsed.el_present);
        assert!(parsed.bl_present);
        assert_eq!(parsed.compat_id, 0);

        // Build minimal faststart MP4 (`ftyp` + `moov` without `dvcC` + `mdat`)
        let mut ftyp = Vec::new();
        write_box(&mut ftyp, b"ftyp", b"mp42\0\0\0\0mp42");

        let mut hdlr = vec![0u8; 12];
        hdlr[8..12].copy_from_slice(b"vide");
        let mut hdlr_box = Vec::new();
        write_box(&mut hdlr_box, b"hdlr", &hdlr);

        let dvh1_body = vec![0u8; 78];
        let mut dvh1_box = Vec::new();
        write_box(&mut dvh1_box, b"dvh1", &dvh1_body);
        let mut stsd_body = vec![0u8; 8];
        stsd_body[7] = 1;
        stsd_body.extend_from_slice(&dvh1_box);
        let mut stsd_box = Vec::new();
        write_box(&mut stsd_box, b"stsd", &stsd_body);

        // Placeholder stco pointing to mdat payload; updated once moov size is known.
        let mut stco_body = vec![0u8; 12];
        stco_body[7] = 1;
        let mut stco_box = Vec::new();
        write_box(&mut stco_box, b"stco", &stco_body);

        let mut stbl_body = Vec::new();
        stbl_body.extend_from_slice(&stsd_box);
        stbl_body.extend_from_slice(&stco_box);
        let mut stbl_box = Vec::new();
        write_box(&mut stbl_box, b"stbl", &stbl_body);
        let mut minf_box = Vec::new();
        write_box(&mut minf_box, b"minf", &stbl_box);
        let mut mdia_body = Vec::new();
        mdia_body.extend_from_slice(&hdlr_box);
        mdia_body.extend_from_slice(&minf_box);
        let mut mdia_box = Vec::new();
        write_box(&mut mdia_box, b"mdia", &mdia_body);
        let mut trak_box = Vec::new();
        write_box(&mut trak_box, b"trak", &mdia_box);
        let mut moov_box = Vec::new();
        write_box(&mut moov_box, b"moov", &trak_box);

        let orig_mdat_payload_off = (ftyp.len() + moov_box.len() + 8) as u32;
        let stco_pos = moov_box
            .windows(4)
            .position(|w| w == b"stco")
            .expect("stco");
        moov_box[stco_pos + 12..stco_pos + 16]
            .copy_from_slice(&orig_mdat_payload_off.to_be_bytes());

        let mut mdat_box = Vec::new();
        write_box(&mut mdat_box, b"mdat", b"ABCD");

        let mut mp4 = Vec::new();
        mp4.extend_from_slice(&ftyp);
        mp4.extend_from_slice(&moov_box);
        mp4.extend_from_slice(&mdat_box);

        let patched = ensure_dvcc_box_in_mp4(mp4).expect("patch dvcC");
        let new_stco_pos = patched
            .windows(4)
            .position(|w| w == b"stco")
            .expect("patched stco");
        let new_off = u32::from_be_bytes(
            patched[new_stco_pos + 12..new_stco_pos + 16]
                .try_into()
                .unwrap(),
        );
        assert_eq!(new_off, orig_mdat_payload_off + 32);
        assert_eq!(&patched[new_off as usize..new_off as usize + 4], b"ABCD");
        // Idempotent when dvcC already exists
        let patched_again = ensure_dvcc_box_in_mp4(patched.clone()).expect("idempotent");
        assert_eq!(patched, patched_again);
    }
}
