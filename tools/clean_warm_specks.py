#!/usr/bin/env python3
"""清除冷色系怪物立绘里的暖色/洋红偏色噪点（红/粉/浅紫小斑点）。

背景：AI 出图偶尔在冰蓝/青色本体上留下 1–5 px 的暗红/粉红杂点、以及浅紫（洋红底混色）霜边，
既不是纯洋红（min(r,b)-g 判据抓不到），也不是本体冷色。
对「本体只有冷色」的怪物，把这类像素替换为邻域内正常冷色像素的众数色（保持硬边平涂）。

判据：
  warm      : r > max(g,b) + thr                     （红/粉红杂点）
  pink-cast : min(r,b) > g + pink_thr 且 r > pink_lum （浅紫/洋红混色，--pink-cast 开启）

用法：
  py -3.15 tools/clean_warm_specks.py <in.png> <out.png> [--thr 6] [--radius 3] [--pink-cast]
"""
import argparse
from collections import Counter

from PIL import Image


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("src")
    ap.add_argument("dst")
    ap.add_argument("--thr", type=int, default=6, help="warm 判据 r > max(g,b)+thr")
    ap.add_argument("--radius", type=int, default=3)
    ap.add_argument("--pink-cast", action="store_true", help="同时清理浅紫（洋红底混色）斑点")
    ap.add_argument("--pink-thr", type=int, default=10, help="pink-cast: min(r,b) > g + pink_thr")
    ap.add_argument("--pink-lum", type=int, default=105, help="pink-cast: r > pink_lum")
    args = ap.parse_args()

    im = Image.open(args.src).convert("RGBA")
    px = im.load()
    W, H = im.size

    def bad(c):
        if c[3] == 0:
            return False
        if c[0] > max(c[1], c[2]) + args.thr:
            return True
        if args.pink_cast and min(c[0], c[2]) > c[1] + args.pink_thr and c[0] > args.pink_lum:
            return True
        return False

    def good(c):
        return c[3] > 0 and not bad(c)

    pts = [(x, y) for y in range(H) for x in range(W) if bad(px[x, y])]

    def snap(x, y):
        for rad in range(1, args.radius + 1):
            nb = []
            for dy in range(-rad, rad + 1):
                for dx in range(-rad, rad + 1):
                    if dx == 0 and dy == 0:
                        continue
                    nx, ny = x + dx, y + dy
                    if 0 <= nx < W and 0 <= ny < H and good(px[nx, ny]):
                        nb.append(px[nx, ny][:3])
            if nb:
                # 众数色；平票时取离原像素亮度最近的
                cnt = Counter(nb)
                best = max(cnt.items(), key=lambda kv: (kv[1], -abs(sum(kv[0]) - sum(px[x, y][:3]))))
                return best[0]
        return None

    fixed = 0
    erased = 0
    for (x, y) in pts:
        c = snap(x, y)
        if c is None:
            px[x, y] = (0, 0, 0, 0)
            erased += 1
        else:
            px[x, y] = (c[0], c[1], c[2], 255)
            fixed += 1

    im.save(args.dst)
    # 复检
    left_warm = sum(1 for yy in range(H) for xx in range(W)
                    if px[xx, yy][3] > 0 and px[xx, yy][0] > max(px[xx, yy][1], px[xx, yy][2]) + max(2, args.thr - 4))
    left_pink = 0
    if args.pink_cast:
        left_pink = sum(1 for yy in range(H) for xx in range(W)
                        if px[xx, yy][3] > 0 and min(px[xx, yy][0], px[xx, yy][2]) > px[xx, yy][1] + max(4, args.pink_thr - 4)
                        and px[xx, yy][0] > args.pink_lum - 10)
    print(f"specks: found={len(pts)} replaced={fixed} erased={erased} leftover_warm={left_warm} leftover_pink={left_pink}")
    print(f"saved -> {args.dst}")


if __name__ == "__main__":
    main()
