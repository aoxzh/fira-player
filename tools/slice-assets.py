"""Fira Player（焰狮影院）品牌图标与 8 态烈焰狮素材切图脚本（v2 精修版）。

改进要点（基于像素级暗色/OLED QA 审查）：
1. 图标圆角采用 4× 超采样抗锯齿蒙版，同时保留 full-bleed 无圆角方形主图（供 iOS / Android 自适应图标）；
2. 若存在高清生成的 `design/raw/fira_icon_master_gen.png`（≥1024px 满铺无边框），优先用作主图标源；
3. 4×2 烈焰狮 8 态透明 WebP：
   - 彻底去除脚下浅粉灰不透明椭圆阴影（低饱和度浅灰连通域清理），在暗色 `#0A080C` / 纯黑 OLED 主题下彻底无灰斑；
   - 清理闭合镂空中的象牙白残余（例如 `happy` 音符横梁之间）；
   - 剔除孤立低对比灰白碎斑（例如 `sleeping` 头部上方残破淡色气泡残片），避免跨格裁切边。
"""

from __future__ import annotations

import os
from collections import deque
from pathlib import Path
import numpy as np
from PIL import Image, ImageDraw, ImageFilter

ROOT = Path(__file__).resolve().parent.parent
RAW = Path(os.environ.get("FIRA_RAW_ASSETS_DIR", str(ROOT / "private" / "raw-assets")))
BRAND_DIR = ROOT / "app" / "assets" / "brand"
MASCOT_DIR = BRAND_DIR / "mascot"

MASTER_GEN = RAW / "fira_icon_master_gen.png"
ICON_SHEET = RAW / "Flaming_lion_video_player_icon_f926e3fe.jpg"
HERO_HEADPHONES = RAW / "image.png_a155b098.jpg"
MASCOT_SHEET = next(RAW.glob("*b6ad3fee*.jpg"), RAW / "mascot_sheet.jpg")

MASCOT_NAMES = [
    ("happy", 0, 0),
    ("roaring", 0, 1),
    ("flying", 0, 2),
    ("thinking", 0, 3),
    ("sleeping", 1, 0),
    ("shocked", 1, 1),
    ("cheering", 1, 2),
    ("sad", 1, 3),
]


def make_smooth_squircle_mask(size: int, corner_ratio: float = 0.22) -> Image.Image:
    """4× 超采样绘制抗锯齿圆角遮罩，消除 1-bit 锯齿台阶。"""
    big = size * 4
    mask = Image.new("L", (big, big), 0)
    ImageDraw.Draw(mask).rounded_rectangle(
        (0, 0, big - 1, big - 1),
        radius=round(big * corner_ratio),
        fill=255,
    )
    return mask.resize((size, size), Image.Resampling.LANCZOS)


def apply_smooth_squircle(rgb_square: Image.Image, size: int = 1024, corner_ratio: float = 0.22) -> Image.Image:
    resized = rgb_square.convert("RGBA").resize((size, size), Image.Resampling.LANCZOS)
    mask = make_smooth_squircle_mask(size, corner_ratio)
    resized.putalpha(mask)
    return resized


def find_dark_tiles(im: Image.Image, expected_rows: int, expected_cols: int) -> list[tuple[int, int, int, int]]:
    arr = np.asarray(im.convert("RGB"), dtype=np.float32)
    bg = np.median(arr[:30, :30].reshape(-1, 3), axis=0)
    dist = np.sqrt(((arr - bg) ** 2).sum(axis=2))
    mask = dist > 95

    def find_runs(scores: np.ndarray, thresh: float, min_len: int) -> list[tuple[int, int]]:
        runs: list[tuple[int, int]] = []
        in_run = False
        start = 0
        for i, v in enumerate(scores):
            if v >= thresh and not in_run:
                in_run = True
                start = i
            elif v < thresh and in_run:
                in_run = False
                if i - start >= min_len:
                    runs.append((start, i))
        if in_run and len(scores) - start >= min_len:
            runs.append((start, len(scores)))
        return runs

    row_runs = find_runs(mask.mean(axis=1), 0.12, 200)
    col_runs = find_runs(mask.mean(axis=0), 0.12, 200)
    assert len(row_runs) == expected_rows and len(col_runs) == expected_cols

    tiles: list[tuple[int, int, int, int]] = []
    for y0, y1 in row_runs:
        for x0, x1 in col_runs:
            sub = mask[y0:y1, x0:x1]
            ys, xs = np.where(sub)
            tiles.append((int(xs.min()) + x0, int(ys.min()) + y0, int(xs.max()) + x0 + 1, int(ys.max()) + y0 + 1))
    return tiles


def build_full_bleed_from_tile(tile_im: Image.Image, size: int = 1024) -> Image.Image:
    rgb = tile_im.convert("RGB")
    tw, th = rgb.size
    side = min(tw, th)
    sq = rgb.crop(((tw - side) // 2, (th - side) // 2, (tw + side) // 2, (th + side) // 2))
    arr = np.asarray(sq, dtype=np.float64)

    sample_ys = np.arange(int(side * 0.22), int(side * 0.78))
    xs = list(range(int(side * 0.03), int(side * 0.06))) + list(range(int(side * 0.94), int(side * 0.97)))
    ys_list, cols_list = [], []
    for y in sample_ys:
        for x in xs:
            p = arr[y, x]
            if p[0] < 135 and p[1] < 60 and p[2] < 80:
                ys_list.append(y)
                cols_list.append(p)
    if len(ys_list) > 50:
        coefs = [np.polyfit(np.asarray(ys_list), np.asarray(cols_list)[:, c], 1) for c in range(3)]
    else:
        coefs = [np.array([0.0, 20.0]), np.array([0.0, 18.0]), np.array([0.0, 42.0])]

    out_y = np.linspace(0, side - 1, size)
    bg_rows = np.stack([np.clip(np.polyval(coefs[c], out_y), 0, 255) for c in range(3)], axis=-1).astype(np.uint8)
    bg_full = Image.fromarray(np.repeat(bg_rows[:, None, :], size, axis=1), mode="RGB")

    trim = max(4, int(side * 0.025))
    inner = sq.crop((trim, trim, side - trim, side - trim)).resize((size, size), Image.Resampling.LANCZOS)
    blend_mask = Image.new("L", (size, size), 0)
    margin = int(size * 0.04)
    ImageDraw.Draw(blend_mask).rounded_rectangle(
        (margin, margin, size - margin, size - margin),
        radius=int(size * 0.18),
        fill=255,
    )
    blend_mask = blend_mask.filter(ImageFilter.GaussianBlur(size * 0.015))
    return Image.composite(inner, bg_full, blend_mask).convert("RGB")


def remove_ivory_and_ground_shadow(cell: Image.Image) -> Image.Image:
    """高质量透明抠图：去象牙底、去脚下粉灰阴影椭圆、去闭合象牙孔洞与淡色碎斑。"""
    rgb = cell.convert("RGB")
    arr = np.asarray(rgb, dtype=np.float32)
    h, w, _ = arr.shape

    border = np.concatenate([arr[0, :, :], arr[-1, :, :], arr[:, 0, :], arr[:, -1, :]], axis=0)
    bg = np.median(border, axis=0)
    dist_bg = np.sqrt(((arr - bg) ** 2).sum(axis=2))

    # 计算每个像素的饱和度与亮度（用于精准剥离低饱和粉灰地板投影 #D2C3C4）
    r, g, b = arr[:, :, 0], arr[:, :, 1], arr[:, :, 2]
    cmax = np.maximum(np.maximum(r, g), b)
    cmin = np.minimum(np.minimum(r, g), b)
    sat = np.where(cmax > 1.0, (cmax - cmin) / np.maximum(cmax, 1.0), 0.0)
    lum = 0.299 * r + 0.587 * g + 0.114 * b

    # 地板阴影特征：位于下半区、低饱和度灰/粉灰、较亮且远离角色深棕色描边
    y_grid = np.broadcast_to(np.arange(h)[:, None], (h, w))
    shadow_like = (y_grid >= int(h * 0.62)) & (sat < 0.17) & (lum > 165.0) & (dist_bg < 90.0)
    # 外部背景候选：紧贴象牙白底 或 脚下粉灰投影
    bg_candidate = (dist_bg < 30.0) | shadow_like

    visited = np.zeros((h, w), dtype=bool)
    q: deque[tuple[int, int]] = deque()
    for x in range(w):
        if bg_candidate[0, x]:
            visited[0, x] = True
            q.append((0, x))
        if bg_candidate[h - 1, x]:
            visited[h - 1, x] = True
            q.append((h - 1, x))
    for y in range(h):
        if bg_candidate[y, 0] and not visited[y, 0]:
            visited[y, 0] = True
            q.append((y, 0))
        if bg_candidate[y, w - 1] and not visited[y, w - 1]:
            visited[y, w - 1] = True
            q.append((y, w - 1))

    while q:
        cy, cx = q.popleft()
        for ny, nx in ((cy - 1, cx), (cy + 1, cx), (cy, cx - 1), (cy, cx + 1)):
            if 0 <= ny < h and 0 <= nx < w and not visited[ny, nx] and bg_candidate[ny, nx]:
                visited[ny, nx] = True
                q.append((ny, nx))

    # 第二遍：清理完全闭合在前景中的背景孔洞（如音符横梁之间、尾巴与后腿缝隙），
    # 兼容暖色描边抗锯齿溢出导致偏暖的浅米白（RGB~[255,230,218]），同时避开角色眼白和奶油肚皮（肚皮面积大且饱和度更高）。
    fg = ~visited
    hole_cand = fg & (((dist_bg < 36.0) & (sat < 0.18) & (lum > 222.0)) | shadow_like)
    seen_h = np.zeros((h, w), dtype=bool)
    for sy in range(h):
        for sx in range(w):
            if hole_cand[sy, sx] and not seen_h[sy, sx]:
                comp = []
                hq = deque([(sy, sx)])
                seen_h[sy, sx] = True
                while hq:
                    cy, cx = hq.popleft()
                    comp.append((cy, cx))
                    for ny, nx in ((cy - 1, cx), (cy + 1, cx), (cy, cx - 1), (cy, cx + 1)):
                        if 0 <= ny < h and 0 <= nx < w and hole_cand[ny, nx] and not seen_h[ny, nx]:
                            seen_h[ny, nx] = True
                            hq.append((ny, nx))
                if 20 <= len(comp) <= 1800:
                    ys_c = np.array([p[0] for p in comp])
                    xs_c = np.array([p[1] for p in comp])
                    # 排除位于头部中央区域的小面积眼睛高光（保留纯净眼白高光）
                    cy_norm = float(ys_c.mean()) / h
                    cx_norm = float(xs_c.mean()) / w
                    in_eye_zone = (0.30 <= cy_norm <= 0.56) and (0.32 <= cx_norm <= 0.68)
                    if not in_eye_zone:
                        for cy, cx in comp:
                            visited[cy, cx] = True

    # 第三遍：连通域净化 —— 去除 `sleeping` 中残破淡色气泡碎斑等极小低饱和孤立碎片
    fg = ~visited
    seen_fg = np.zeros((h, w), dtype=bool)
    for sy in range(h):
        for sx in range(w):
            if fg[sy, sx] and not seen_fg[sy, sx]:
                comp = []
                fq = deque([(sy, sx)])
                seen_fg[sy, sx] = True
                while fq:
                    cy, cx = fq.popleft()
                    comp.append((cy, cx))
                    for ny, nx in ((cy - 1, cx), (cy + 1, cx), (cy, cx - 1), (cy, cx + 1)):
                        if 0 <= ny < h and 0 <= nx < w and fg[ny, nx] and not seen_fg[ny, nx]:
                            seen_fg[ny, nx] = True
                            fq.append((ny, nx))
                if len(comp) < 850:
                    ys_c = np.array([p[0] for p in comp])
                    xs_c = np.array([p[1] for p in comp])
                    mean_sat = float(sat[ys_c, xs_c].mean())
                    mean_lum = float(lum[ys_c, xs_c].mean())
                    min_lum = float(lum[ys_c, xs_c].min())
                    if (mean_sat < 0.22 and mean_lum > 180.0 and min_lum > 115.0) or (
                        len(comp) < 260 and mean_sat < 0.22 and mean_lum > 165.0
                    ):
                        for cy, cx in comp:
                            visited[cy, cx] = True

    # 生成抗锯齿边缘 alpha，并对边缘轻微去亮底色溢出
    alpha = np.where(visited, 0.0, 255.0).astype(np.float32)
    bg_img = Image.fromarray((visited.astype(np.uint8) * 255))
    near_bg = np.asarray(bg_img.filter(ImageFilter.MaxFilter(5))) > 0
    edge = (~visited) & near_bg
    soft_alpha = np.clip((dist_bg - 22.0) / 38.0, 0.0, 1.0) * 255.0
    alpha = np.where(edge, np.minimum(alpha, soft_alpha), alpha)

    alpha_img = Image.fromarray(alpha.astype(np.uint8), mode="L").filter(ImageFilter.GaussianBlur(0.55))
    rgba = rgb.convert("RGBA")
    rgba.putalpha(alpha_img)

    bbox = alpha_img.point(lambda p: 255 if p > 18 else 0).getbbox()
    assert bbox is not None, "Empty mascot cell"
    cropped = rgba.crop(bbox)
    cw, ch = cropped.size
    canvas_size = 512
    target_max = int(canvas_size * 0.88)
    scale = target_max / max(cw, ch)
    resized = cropped.resize((round(cw * scale), round(ch * scale)), Image.Resampling.LANCZOS)
    canvas = Image.new("RGBA", (canvas_size, canvas_size), (0, 0, 0, 0))
    canvas.paste(
        resized,
        ((canvas_size - resized.width) // 2, (canvas_size - resized.height) // 2),
        resized,
    )
    return canvas


def main() -> None:
    BRAND_DIR.mkdir(parents=True, exist_ok=True)
    MASCOT_DIR.mkdir(parents=True, exist_ok=True)

    # 1. 主应用图标：优先使用高清满铺生成主图，否则从 3x2 网格 R2C2 无缝重建
    sheet = Image.open(ICON_SHEET)
    tiles = find_dark_tiles(sheet, expected_rows=2, expected_cols=3)

    if MASTER_GEN.exists():
        print(f"Using native high-res master icon: {MASTER_GEN.name}")
        raw_master = Image.open(MASTER_GEN).convert("RGB")
        mw, mh = raw_master.size
        side = min(mw, mh)
        full_bleed = raw_master.crop(((mw - side) // 2, (mh - side) // 2, (mw + side) // 2, (mh + side) // 2))
        full_bleed = full_bleed.resize((1024, 1024), Image.Resampling.LANCZOS)
    else:
        print("Using R2C2 tile fallback for master icon")
        full_bleed = build_full_bleed_from_tile(sheet.crop(tiles[4]), size=1024)

    # 导出：满铺不透明 1024x1024（iOS App Store / Android Adaptive 背景源）
    full_bleed.save(BRAND_DIR / "icon_full_bleed.png", format="PNG")
    # 导出：4× 抗锯齿圆角主图标
    squircle_1024 = apply_smooth_squircle(full_bleed, size=1024, corner_ratio=0.22)
    squircle_1024.save(ROOT / "icon.webp", format="WEBP", quality=95, method=6)
    squircle_1024.save(ROOT / "app" / "app_icon.png", format="PNG")
    squircle_1024.resize((512, 512), Image.Resampling.LANCZOS).save(BRAND_DIR / "mark.png", format="PNG")
    ico_sizes = [(16, 16), (24, 24), (32, 32), (48, 48), (64, 64), (128, 128), (256, 256)]
    squircle_1024.save(BRAND_DIR / "tray_icon.ico", format="ICO", sizes=ico_sizes)

    # 备选图标 1（R1C1 Ready to Play）与备选图标 2（高清戴耳机主图）
    ready_fb = build_full_bleed_from_tile(sheet.crop(tiles[0]), size=512)
    apply_smooth_squircle(ready_fb, size=512).save(BRAND_DIR / "alt_ready_to_play.webp", format="WEBP", quality=92, method=6)

    hero = Image.open(HERO_HEADPHONES)
    hero_tiles = find_dark_tiles(hero, expected_rows=1, expected_cols=1)
    hero_fb = build_full_bleed_from_tile(hero.crop(hero_tiles[0]), size=512)
    apply_smooth_squircle(hero_fb, size=512).save(BRAND_DIR / "alt_headphones.webp", format="WEBP", quality=92, method=6)

    # 2. 精修切分 8 态透明底烈焰狮表情图
    mascot_sheet = Image.open(MASCOT_SHEET)
    msw, msh = mascot_sheet.size
    cell_w, cell_h = msw / 4.0, msh / 2.0
    for name, row, col in MASCOT_NAMES:
        cell = mascot_sheet.crop((round(col * cell_w), round(row * cell_h), round((col + 1) * cell_w), round((row + 1) * cell_h)))
        sprite = remove_ivory_and_ground_shadow(cell)
        out_path = MASCOT_DIR / f"{name}.webp"
        sprite.save(out_path, format="WEBP", quality=92, method=6)
        print(f"Refined mascot sprite: {out_path.name}")

    print("Asset refinement complete.")


if __name__ == "__main__":
    main()
