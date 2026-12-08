#!/usr/bin/env python3
"""把 AI 生成的角色图抠背景、去水印、缩到游戏尺寸 80x80 透明 sprite。

方法：从四角 flood fill，去掉与边缘连通的浅色棋盘格背景（保住被包围的浅色剑）。
"""
from __future__ import annotations
from collections import deque
from pathlib import Path
from PIL import Image

ROOT = Path(__file__).resolve().parents[1]
SRC = ROOT / "generated-images/Pixel_art_game_character_sprit_2026-11-30T06-08-30.png"
OUT = ROOT / "docs/player_attack_generated_80.png"


def is_bg(px) -> bool:
    r, g, b = px[:3]
    # 浅色近灰（棋盘格背景 215~230，剑刃更亮且偏冷，但剑被角色包围不与边缘连通）
    return r > 195 and g > 195 and b > 195 and max(r, g, b) - min(r, g, b) < 25


def main():
    im = Image.open(SRC).convert("RGBA")
    w, h = im.size
    pix = im.load()

    visited = [[False] * h for _ in range(w)]
    q = deque()
    # 从四条边的浅色像素起步
    for x in range(w):
        for y in (0, h - 1):
            if is_bg(pix[x, y]):
                q.append((x, y)); visited[x][y] = True
    for y in range(h):
        for x in (0, w - 1):
            if is_bg(pix[x, y]):
                q.append((x, y)); visited[x][y] = True

    while q:
        x, y = q.popleft()
        pix[x, y] = (0, 0, 0, 0)
        for nx, ny in ((x+1,y),(x-1,y),(x,y+1),(x,y-1)):
            if 0 <= nx < w and 0 <= ny < h and not visited[nx][ny] and is_bg(im.getpixel((nx, ny))):
                visited[nx][ny] = True
                q.append((nx, ny))

    # 缩到 80x80（最近邻，保持像素）
    im = im.resize((80, 80), Image.Resampling.NEAREST)
    im.save(OUT)
    print("saved:", OUT.relative_to(ROOT), im.size)


if __name__ == "__main__":
    main()
