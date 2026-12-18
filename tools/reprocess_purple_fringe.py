"""紫色/粉色本体怪的轮廓洋红噪点重处理（一次性修正用，可复用）。

流程：原图 -> 抠洋红底 -> 清水印(components) -> 去小岛 -> 去毛刺 -> 裁内容
      -> BOX 缩到「逻辑网格」(目标 240 画布 / 2，偶数对齐) -> alpha 阈值
      -> 清右下角亮粉水印块 -> 轮廓环按最近内部像素重着色（去粉红/酒红噪边）
      -> 2x 最近邻放大回 240 画布（偶数偏移对齐）

用法:
    py -3.15 tools/reprocess_purple_fringe.py <raw_ai_png> <ref_png> <out_240_png>
"""
import sys

from PIL import Image

import prep_monster_hd as P

CANVAS = 240
GRID = 2


def is_rim(px, w, h, x, y):
    for dx in (-1, 0, 1):
        for dy in (-1, 0, 1):
            if dx == 0 and dy == 0:
                continue
            xx, yy = x + dx, y + dy
            if xx < 0 or yy < 0 or xx >= w or yy >= h or px[xx, yy][3] == 0:
                return True
    return False


def lum(c):
    return 0.3 * c[0] + 0.59 * c[1] + 0.11 * c[2]


def main(raw_path, ref_path, out_path):
    raw = Image.open(raw_path)
    im, _ = P.cut_magenta(raw)
    im = P.clear_watermark(im, mode="components")
    im = P.drop_small_islands(im, min_px=30)
    im = P.despeckle(im, passes=2, min_nb=3)
    content = im.crop(im.getbbox())
    cw, ch = content.size

    ref = Image.open(ref_path).convert("RGBA")
    rbb = ref.getbbox()
    rw, rh = ref.size
    box_h = (rbb[3] - rbb[1]) / rh * CANVAS
    k = box_h / ch
    tw, th = max(GRID, round(cw * k / GRID) * GRID), CANVAS
    th = max(GRID, round(th / GRID) * GRID)
    lw, lh = tw // GRID, th // GRID

    art = P.premultiplied_resize(content, (lw, lh), Image.BOX)
    px = art.load()
    for y in range(lh):
        for x in range(lw):
            r, g, b, a = px[x, y]
            px[x, y] = (r, g, b, 0) if a < 8 else (r, g, b, 255)

    # 1) 右下角亮粉水印块
    for y in range(int(lh * 0.86), lh):
        for x in range(int(lw * 0.80), lw):
            r, g, b, a = px[x, y]
            if a and r > g + 15 and b > g + 8 and lum((r, g, b)) > 105:
                px[x, y] = (0, 0, 0, 0)

    # 2) 轮廓环重着色：取最近的非轮廓不透明邻居平均色；没有则删
    rim = [(x, y) for y in range(lh) for x in range(lw)
           if px[x, y][3] > 0 and is_rim(px, lw, lh, x, y)]
    rimset = set(rim)
    newc = {}
    deleted = 0
    for (x, y) in rim:
        if px[x, y][3] == 0:
            continue
        best = None
        for rad in range(1, 4):
            cs = []
            for dx in range(-rad, rad + 1):
                for dy in range(-rad, rad + 1):
                    if max(abs(dx), abs(dy)) != rad:
                        continue
                    xx, yy = x + dx, y + dy
                    if 0 <= xx < lw and 0 <= yy < lh and px[xx, yy][3] > 0 and (xx, yy) not in rimset:
                        cs.append(px[xx, yy][:3])
            if cs:
                best = tuple(round(sum(c[i] for c in cs) / len(cs)) for i in range(3))
                break
        if best is None:
            newc[(x, y)] = (0, 0, 0, 0)
            deleted += 1
        else:
            newc[(x, y)] = best + (255,)
    for (x, y), c in newc.items():
        px[x, y] = c

    # 3) 删孤立像素（4 邻域无连接）
    for y in range(lh):
        for x in range(lw):
            if px[x, y][3] == 0:
                continue
            n4 = sum(1 for dx, dy in ((1, 0), (-1, 0), (0, 1), (0, -1))
                     if 0 <= x + dx < lw and 0 <= y + dy < lh and px[x + dx, y + dy][3] > 0)
            if n4 == 0:
                px[x, y] = (0, 0, 0, 0)

    up = art.resize((lw * GRID, lh * GRID), Image.NEAREST)
    cv = Image.new("RGBA", (CANVAS, CANVAS), (0, 0, 0, 0))
    ox = ((CANVAS - up.width) // 2) // GRID * GRID
    oy = ((CANVAS - up.height) // 2) // GRID * GRID
    cv.alpha_composite(up, (ox, oy))
    cv.save(out_path)
    print(f"logical {lw}x{lh} -> {up.size} at {ox},{oy} rim={len(rim)} deleted={deleted} bbox={cv.getbbox()}")


if __name__ == "__main__":
    main(sys.argv[1], sys.argv[2], sys.argv[3])
