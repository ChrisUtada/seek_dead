#!/usr/bin/env python3
"""怪物立绘后处理：AI 洋红底原图 -> *_hd.png（保持与原图相同的画面占比）。

与 tools/prep_weapon_icon.py 的差别：
  1. 不做 96/48 双尺寸，也不做方形留白；输出尺寸按原图同比例放大（96 -> 120 即 1.25x）。
  2. 画布占比对齐原图：按原图内容 bbox 占画布的比例，把新图缩放到同样的比例，
     这样游戏里 set_enemy_art() 按 48*art_scale 定尺寸时，怪物大小不会因为换 HD 而变。
  3. 缩放默认 LANCZOS（平滑保留细节）。2026-12-14 用户拍板走「D 方案」：
     240 贴图 + 引擎 LINEAR + mipmap，显示框 120（art_scale 2.5）→ 2:1 降采样，
     细节比像素化版多得多。要旧口径（纯像素）用 --resample box。

用法：
  py -3.15 tools/prep_monster_hd.py <AI原图.png> <enemy_id> --canvas 120 \
      --ref assets/characters/<enemy_id>/idle_01.png --out .workbuddy/art_trials/monster_hd
"""
import argparse
import os

from PIL import Image, ImageChops

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
BG = (29, 18, 25, 255)


def cut_magenta(im: Image.Image, thr: float = 0.55):
    """洋红底抠图（2026-12-14 改判据）。

    旧的 m = min(R,B)-G 会把「淡紫发光」也当背景（AI 底是 (200,67,155) 这种软洋红，
    盾面裂纹是 (191,157,210)，两者 m 只差 50），在盾上挖出一堆洞。
    改用比例判据：R、B 都很高而 G 明显低于它们 → 背景。
      bg(200,67,155): g < 0.6*R  ✓ 判背景
      裂光(191,157,210): g=157 > 0.6*R ✗ 保留
    """
    rgb = im.convert("RGB")
    src = rgb.tobytes()
    out = rgb.convert("RGBA")
    data = bytearray(out.tobytes())
    cut = 0
    for i in range(len(src) // 3):
        r, g, b = src[3 * i], src[3 * i + 1], src[3 * i + 2]
        if r > 70 and b > 70 and g < thr * min(r, b):
            data[4 * i + 3] = 0
            cut += 1
    return Image.frombytes("RGBA", rgb.size, bytes(data)), cut


def clear_watermark(im: Image.Image, margin: int = 0, mode: str = "rect"):
    """AI 强制水印区（1024 坐标 x>=870, y>=915），按图比例换算后清成透明。

    mode="rect"：整块矩形清空。
    mode="components"：只删「整体都落在水印区里」的连通块（水印文字本身），
    主体若只是边缘探进水印区（如长袍下摆）则完整保留。
    """
    w, h = im.size
    x0, y0 = int(w * 870 / 1024) - margin, int(h * 915 / 1024) - margin
    px = im.load()
    if mode == "components":
        seen = bytearray(w * h)
        for sy in range(h):
            for sx in range(w):
                if seen[sy * w + sx] or px[sx, sy][3] == 0:
                    continue
                stack = [(sx, sy)]
                seen[sy * w + sx] = 1
                comp = []
                minx = maxx = sx
                miny = maxy = sy
                while stack:
                    x, y = stack.pop()
                    comp.append((x, y))
                    if x < minx: minx = x
                    if x > maxx: maxx = x
                    if y < miny: miny = y
                    if y > maxy: maxy = y
                    for dx in (-1, 0, 1):
                        for dy in (-1, 0, 1):
                            nx, ny = x + dx, y + dy
                            if 0 <= nx < w and 0 <= ny < h and not seen[ny * w + nx] and px[nx, ny][3] > 0:
                                seen[ny * w + nx] = 1
                                stack.append((nx, ny))
                if minx >= x0 and miny >= y0:
                    for x, y in comp:
                        px[x, y] = (0, 0, 0, 0)
        return im
    for y in range(max(0, y0), h):
        for x in range(max(0, x0), w):
            px[x, y] = (0, 0, 0, 0)
    return im



def premultiplied_resize(im: Image.Image, size, filt) -> Image.Image:
    """预乘 alpha 再缩放。

    背景像素的 RGB 仍是洋红（只把 A 置 0），直接 LANCZOS 会把洋红混进轮廓，
    出来一圈粉色毛边（2026-12-14 用户实测反馈）。预乘后透明像素贡献为 0，
    缩完再除回去，边缘就干净了。
    """
    a = im.getchannel("A")
    r, g, b = im.convert("RGB").split()
    prem = Image.merge("RGB", [ImageChops.multiply(c, a) for c in (r, g, b)])
    prem = prem.resize(size, filt)
    a2 = a.resize(size, filt)
    out = Image.new("RGBA", size)
    pp, pa, oo = prem.load(), a2.load(), out.load()
    for y in range(size[1]):
        for x in range(size[0]):
            al = pa[x, y]
            if al == 0:
                oo[x, y] = (0, 0, 0, 0)
            else:
                pr, pg, pb = pp[x, y]
                oo[x, y] = (min(255, round(pr * 255 / al)),
                            min(255, round(pg * 255 / al)),
                            min(255, round(pb * 255 / al)), al)
    return out



def defringe(im: Image.Image, thr: int = 4, passes: int = 3) -> Image.Image:
    """清掉抠底残留的洋红毛边：只动紧贴透明区的边界像素。

    AI 原图在主体边缘把洋红做成了抗锯齿过渡，m = min(R,B)-G 还有些许正值，
    硬阈值留不住也放不掉，缩到 240 就是一圈粉色小点。
    处理：边界且 m>thr → 透明；边界且 0<m<=thr → 把洋红偏色扣回去（R/B 各减 m）。
    主体内部的深紫（m 约 0~8）不碰，避免在袍子上挖洞。
    """
    im = im.convert("RGBA")
    w, h = im.size
    for _ in range(passes):
        px = im.load()
        batch = []
        for y in range(h):
            for x in range(w):
                r, g, b, a = px[x, y]
                if a == 0:
                    continue
                near = False
                for dy in (-1, 0, 1):
                    for dx in (-1, 0, 1):
                        nx, ny = x + dx, y + dy
                        if 0 <= nx < w and 0 <= ny < h and px[nx, ny][3] == 0:
                            near = True
                            break
                    if near:
                        break
                if not near:
                    continue
                m = min(r, b) - g
                if m > thr:
                    batch.append((x, y, None))
                elif m > 0:
                    batch.append((x, y, m))
        for x, y, m in batch:
            r, g, b, a = px[x, y]
            if m is None:
                px[x, y] = (0, 0, 0, 0)
            else:
                px[x, y] = (max(0, r - m), g, max(0, b - m), a)
    return im



def drop_small_islands(im: Image.Image, min_px: int = 40) -> Image.Image:
    """删掉抠底后残留的孤立小岛（AI 底噪、抗锯齿残点）。

    这些 1~2 像素的点会把 getbbox() 撑到整张画布，导致内容占比算错、立绘缩小。
    """
    im = im.convert("RGBA")
    w, h = im.size
    px = im.load()
    seen = bytearray(w * h)
    for sy in range(h):
        for sx in range(w):
            if px[sx, sy][3] == 0 or seen[sy * w + sx]:
                continue
            stack = [(sx, sy)]
            seen[sy * w + sx] = 1
            comp = []
            while stack:
                x, y = stack.pop()
                comp.append((x, y))
                for dx, dy in ((1, 0), (-1, 0), (0, 1), (0, -1)):
                    nx, ny = x + dx, y + dy
                    if 0 <= nx < w and 0 <= ny < h and not seen[ny * w + nx] and px[nx, ny][3] > 0:
                        seen[ny * w + nx] = 1
                        stack.append((nx, ny))
            if len(comp) < min_px:
                for x, y in comp:
                    px[x, y] = (0, 0, 0, 0)
    return im



def despeckle(im: Image.Image, passes: int = 2, min_nb: int = 2) -> Image.Image:
    """去掉轮廓周围的碎点（AI 像素风自带的抖动噪点）。

    8 邻域里不透明邻居少于 min_nb 的像素 → 透明。跑两遍能清掉 3~4 像素的散点，
    同时保留主体（主体边缘像素至少有 3 个邻居）。
    """
    im = im.convert("RGBA")
    w, h = im.size
    for _ in range(passes):
        px = im.load()
        kill = []
        for y in range(h):
            for x in range(w):
                if px[x, y][3] == 0:
                    continue
                nb = 0
                for dy in (-1, 0, 1):
                    for dx in (-1, 0, 1):
                        if dx == 0 and dy == 0:
                            continue
                        nx, ny = x + dx, y + dy
                        if 0 <= nx < w and 0 <= ny < h and px[nx, ny][3] > 0:
                            nb += 1
                if nb < min_nb:
                    kill.append((x, y))
        for x, y in kill:
            px[x, y] = (0, 0, 0, 0)
    return im



def open_alpha(im: Image.Image, k: int = 3) -> Image.Image:
    """对 alpha 做形态学开运算（先腐蚀再膨胀）。

    AI 出图会在轮廓外撒一圈碎渣（不是洋红，抠不掉），开运算能把 1~2px 的毛刺和散点
    抹平，同时保住主体的尖刺（k=3 时 3px 以上的结构不受影响）。
    """
    from PIL import ImageFilter
    im = im.convert("RGBA")
    a = im.getchannel("A").filter(ImageFilter.MinFilter(k)).filter(ImageFilter.MaxFilter(k))
    out = im.copy()
    out.putalpha(a)
    return out



def smooth_alpha(im: Image.Image, radius: float = 1.0, thr: int = 110) -> Image.Image:
    """把 alpha 磨平后再二值化：消掉 AI 抖动造成的锯齿碎边。

    先对 alpha 做小半径高斯模糊（只在 alpha 上，不碰颜色），再按 thr 重新二值化，
    轮廓就变成一条连续平滑的线；之后再降采样不会出现“毛刺+碎点”。
    """
    from PIL import ImageFilter
    im = im.convert("RGBA")
    a = im.getchannel("A").filter(ImageFilter.GaussianBlur(radius))
    lut = [255 if v >= thr else 0 for v in range(256)]
    a = a.point(lut)
    out = im.copy()
    out.putalpha(a)
    return out


def edge_decolor(im: Image.Image, thr: int = 10) -> Image.Image:
    """只在边界像素上去掉洋红偏色（不动 alpha，避免轮廓被啃出缺口）。"""
    im = im.convert("RGBA")
    w, h = im.size
    px = im.load()
    for y in range(h):
        for x in range(w):
            r, g, b, a = px[x, y]
            if a == 0:
                continue
            near = False
            for dy in (-1, 0, 1):
                for dx in (-1, 0, 1):
                    nx, ny = x + dx, y + dy
                    if 0 <= nx < w and 0 <= ny < h and px[nx, ny][3] == 0:
                        near = True
                        break
                if near:
                    break
            if not near:
                continue
            m = min(r, b) - g
            if m > thr:
                # 洋红偏多：按绿色通道把 R/B 拉回中性，亮度不塌
                px[x, y] = (min(r, g + 24), g, min(b, g + 40), a)
    return im



def kill_pink(im: Image.Image) -> Image.Image:
    """把剪影内部残留的「洋红混色」像素还原成中性灰（不去 alpha、不啃轮廓）。

    AI 在手指缝/剑柄缝隙这类小区域里，颜色是主体与洋红底混出来的（如 (209,93,185)），
    g 远低于 r/b。判定：r>130 且 b>120 且 g < 0.62*min(r,b) → 属于混色，减掉洋红偏色。
    真正的淡紫裂纹 (191,157,210) 不触发（g=157 > 118）。
    """
    im = im.convert("RGBA")
    px = im.load()
    w, h = im.size
    n = 0
    for y in range(h):
        for x in range(w):
            r, g, b, a = px[x, y]
            if a == 0:
                continue
            lo = min(r, b)
            if r > 60 and b > 60 and g < 0.70 * lo:
                m = lo - g
                px[x, y] = (max(0, r - m), g, max(0, b - m), a)
                n += 1
    return im



def drop_pink_blobs(im: Image.Image, thr: int = 22, max_px: int = 40) -> Image.Image:
    """删掉剪影里小块的洋红残留（手指缝/剑柄缝隙里的混色）。

    做法：先找出「洋红度 min(R,B)-G > thr」的不透明像素，按 4 邻域做连通块；
    面积 < max_px 的小块整块置透明（本来就是缝里的底色），
    大块（例如盾面淡紫裂纹）保留不动。
    """
    im = im.convert("RGBA")
    w, h = im.size
    px = im.load()
    seen = bytearray(w * h)
    for sy in range(h):
        for sx in range(w):
            if seen[sy * w + sx] or px[sx, sy][3] == 0:
                continue
            r, g, b, _ = px[sx, sy]
            if min(r, b) - g <= thr:
                continue
            stack = [(sx, sy)]
            seen[sy * w + sx] = 1
            comp = []
            while stack:
                x, y = stack.pop()
                comp.append((x, y))
                for dx, dy in ((1, 0), (-1, 0), (0, 1), (0, -1)):
                    nx, ny = x + dx, y + dy
                    if 0 <= nx < w and 0 <= ny < h and not seen[ny * w + nx]:
                        cr, cg, cb, ca = px[nx, ny]
                        if ca > 0 and min(cr, cb) - cg > thr:
                            seen[ny * w + nx] = 1
                            stack.append((nx, ny))
            if len(comp) < max_px:
                for x, y in comp:
                    px[x, y] = (0, 0, 0, 0)
    return im



def purge_pink_edge(im: Image.Image, thr: int = 10, rounds: int = 1) -> Image.Image:
    """去掉贴着轮廓的洋红混色毛边（深底上会显成粉红噪点）。

    只处理「不透明 + 8 邻域里有透明像素 + 洋红度 min(R,B)-G > thr」的像素，置透明。
    不碰内部像素（避免误伤淡紫/粉色的本体配色）。
    """
    im = im.convert("RGBA")
    w, h = im.size
    px = im.load()
    for _ in range(rounds):
        kill = []
        fix = []
        for y in range(h):
            for x in range(w):
                r, g, b, a = px[x, y]
                m = min(r, b) - g
                if a == 0 or m <= thr:
                    continue
                # 暖色（红/橙/黄）的 min(R,B)-G 天然为负，不受影响，无需额外保护
                edge = False
                for dx in (-1, 0, 1):
                    for dy in (-1, 0, 1):
                        if dx == 0 and dy == 0:
                            continue
                        xx, yy = x + dx, y + dy
                        if xx < 0 or yy < 0 or xx >= w or yy >= h or px[xx, yy][3] == 0:
                            edge = True
                            break
                    if edge:
                        break
                if edge:
                    kill.append((x, y))
                elif m > thr * 2.5:
                    # 内部的洋红混色（缩放把底色混进主体 1px 层）：扣掉洋红而不是挖洞
                    fix.append((x, y, m))
        if not kill and not fix:
            break
        for x, y in kill:
            px[x, y] = (0, 0, 0, 0)
        for x, y, m in fix:
            r, g, b, a = px[x, y]
            px[x, y] = (max(0, r - m), g, max(0, b - m), a)
    return im



def final_clean(im: Image.Image, pink_thr: int = 6, grey_sat: int = 18, grey_lum: int = 0,
                island_max: int = 8, rounds: int = 4) -> Image.Image:
    """输出前最后一轮清边（2026-12-15 用户反馈"描边脏 + 孤儿噪点"后加）：

    1. 多轮清贴轮廓像素：洋红度 m>pink_thr → 透明；低饱和灰边（sat<grey_sat 且 lum>grey_lum）→ 透明
    2. 删面积 <= island_max 的孤立连通块
    3. 删 4 邻域无连接的孤立像素（只靠斜角挂着的 1px 噪点）
    """
    im = im.convert("RGBA")
    w, h = im.size
    px = im.load()

    def edge(x, y):
        for dx in (-1, 0, 1):
            for dy in (-1, 0, 1):
                if dx == 0 and dy == 0:
                    continue
                xx, yy = x + dx, y + dy
                if xx < 0 or yy < 0 or xx >= w or yy >= h or px[xx, yy][3] == 0:
                    return True
        return False

    for _ in range(rounds):
        kill = []
        for y in range(h):
            for x in range(w):
                r, g, b, a = px[x, y]
                if a == 0 or not edge(x, y):
                    continue
                sat = max(r, g, b) - min(r, g, b)
                lum = 0.3 * r + 0.59 * g + 0.11 * b
                grey_hit = grey_lum > 0 and sat < grey_sat and lum > grey_lum
                if (min(r, b) - g) > pink_thr or grey_hit:
                    kill.append((x, y))
        if not kill:
            break
        for x, y in kill:
            px[x, y] = (0, 0, 0, 0)

    seen = bytearray(w * h)
    for sy in range(h):
        for sx in range(w):
            if seen[sy * w + sx] or px[sx, sy][3] == 0:
                continue
            st = [(sx, sy)]
            seen[sy * w + sx] = 1
            comp = []
            while st:
                x, y = st.pop()
                comp.append((x, y))
                for dx in (-1, 0, 1):
                    for dy in (-1, 0, 1):
                        nx, ny = x + dx, y + dy
                        if 0 <= nx < w and 0 <= ny < h and not seen[ny * w + nx] and px[nx, ny][3] > 0:
                            seen[ny * w + nx] = 1
                            st.append((nx, ny))
            if len(comp) <= island_max:
                for x, y in comp:
                    px[x, y] = (0, 0, 0, 0)

    for y in range(h):
        for x in range(w):
            if px[x, y][3] == 0:
                continue
            n4 = sum(1 for dx, dy in ((1, 0), (-1, 0), (0, 1), (0, -1))
                     if 0 <= x + dx < w and 0 <= y + dy < h and px[x + dx, y + dy][3] > 0)
            if n4 == 0:
                px[x, y] = (0, 0, 0, 0)
    return im


def mean_l(im: Image.Image) -> float:
    px = [(c[0], c[1], c[2]) for c in im.getdata() if c[3] > 200]
    if not px:
        return 0.0
    return sum((r * 299 + g * 587 + b * 114) // 1000 for r, g, b in px) / len(px)


def apply_gamma(im: Image.Image, g: float):
    if abs(g - 1.0) < 1e-4:
        return im
    tab = [min(255, round(((i / 255.0) ** (1.0 / g)) * 255)) for i in range(256)]
    out = im.copy()
    dst = out.load()
    for y in range(im.height):
        for x in range(im.width):
            r, gg, b, a = im.getpixel((x, y))
            if a == 0:
                continue
            dst[x, y] = (tab[r], tab[gg], tab[b], a)
    return out


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("raw")
    ap.add_argument("eid")
    ap.add_argument("--canvas", type=int, default=240, help="输出画布边长（D 方案 240；旧像素口径 120）")
    ap.add_argument("--ref", help="原 96 图，用来对齐画面占比；不给则内容撑满画布")
    ap.add_argument("--out", required=True)
    ap.add_argument("--gamma", type=float, default=1.0, help="<1 压暗 / >1 提亮")
    ap.add_argument("--alpha-thr", type=int, default=8, help="视为不透明的 alpha 下限")
    ap.add_argument("--name", default=None, help="输出文件名（默认 <eid>_hd.png）")
    ap.add_argument("--fit-height", action="store_true", help="只按高度对齐（宽度允许略超原图占比），避免窄高怪被宽度上限压矮")
    ap.add_argument("--watermark-mode", choices=["rect", "components"], default="rect", help="rect=整块清水印区；components=只删水印文字块（主体探入水印区时用）")
    ap.add_argument("--final-clean", action="store_true", help="输出前清脏描边/孤儿噪点（贴边洋红偏色、孤立小连通块、斜角孤点）")
    ap.add_argument("--grey-rim-lum", type=int, default=0, metavar="LUM", help="--final-clean 时同时清「低饱和灰边」：sat<18 且 lum>LUM（默认 0=关，深灰/金属本体怪别开）")
    ap.add_argument("--wipe-wm-text", action="store_true", help="清掉右下角水印文字残留（低饱和浅灰像素）")
    ap.add_argument("--no-pink-clean", action="store_true", help="跳过 kill_pink / drop_pink_blobs（紫/粉本体配色的怪用了会挖洞）")
    ap.add_argument("--purge-pink-edge", type=int, default=-1, metavar="THR", help="清理贴着轮廓的洋红混色毛边（阈值，建议 10）")
    ap.add_argument("--despeckle", type=int, default=0, help="轮廓毛刺清理遍数（0=关；建议 2，仅清 raw 尺度的细碎毛刺）")
    ap.add_argument("--pixel-grid", type=int, default=1, metavar="G", help=">1 时先缩到 1/G 逻辑网格再最近邻放大到目标尺寸（去抖动噪点，保留硬像素块）")
    ap.add_argument("--pixel-grid-mode", choices=["box", "center"], default="box",
                    help="box=逻辑格内平均（平滑，AI 像素块与逻辑格错位时会糊） / center=逻辑格中心最近邻取样（保硬边，锐利）")
    ap.add_argument("--resample", choices=["lanczos", "box"], default="lanczos",
                    help="lanczos=平滑（D 方案默认）/ box=面积平均（旧像素口径）")
    args = ap.parse_args()

    os.makedirs(args.out, exist_ok=True)
    im, cut = cut_magenta(Image.open(args.raw))
    im = clear_watermark(im, mode=args.watermark_mode)
    im = drop_small_islands(im, min_px=30)
    if args.despeckle:
        im = despeckle(im, passes=args.despeckle, min_nb=3)
    bb = im.getbbox()
    if bb is None:
        raise SystemExit("全部透明：洋红度阈值可能不对")
    content = im.crop(bb)
    cw, ch = content.size

    # 原图（96）的内容占画布比例 -> 目标画布上的目标内容尺寸
    if args.ref:
        ref = Image.open(args.ref).convert("RGBA")
        rbb = ref.getbbox()
        rw, rh = ref.size
        cwr, chr_ = rbb[2] - rbb[0], rbb[3] - rbb[1]
        box_w = cwr / rw * args.canvas
        box_h = chr_ / rh * args.canvas
    else:
        box_w = box_h = args.canvas * 0.98
    k = (box_h / ch) if args.fit_height else min(box_w / cw, box_h / ch)
    tw, th = max(1, round(cw * k)), max(1, round(ch * k))

    filt = Image.LANCZOS if args.resample == "lanczos" else Image.BOX
    if args.pixel_grid > 1:
        g = args.pixel_grid
        # 目标尺寸先对齐到 g 的整数倍：否则（如 131 奇数宽）最近邻放大倍率非整数，
        # 逻辑像素块宽窄不一（1/2/3px 混排），实机 240→120 LINEAR+mipmap 缩采时会糊成渐变
        tw = max(g, round(tw / g) * g)
        th = max(g, round(th / g) * g)
        cell_filt = Image.NEAREST if args.pixel_grid_mode == "center" else Image.BOX
        art = premultiplied_resize(content, (max(1, tw // g), max(1, th // g)), cell_filt)
        art = premultiplied_resize(art, (tw, th), Image.NEAREST)
    else:
        art = premultiplied_resize(content, (tw, th), filt)
    if abs(args.gamma - 1.0) > 1e-4:
        art = apply_gamma(art, args.gamma)
    # 去边缘半透明脏边：alpha 低于阈值的直接清掉（降采样会在轮廓留下灰边）
    px = art.load()
    for y in range(th):
        for x in range(tw):
            r, g, b, a = px[x, y]
            px[x, y] = (r, g, b, 0) if a < args.alpha_thr else (r, g, b, 255)

    art = edge_decolor(art)
    if not args.no_pink_clean:
        art = kill_pink(art)
        art = drop_pink_blobs(art)
    if args.purge_pink_edge >= 0:
        art = purge_pink_edge(art, thr=args.purge_pink_edge)

    if args.wipe_wm_text:
        # 先删右下水印角落里的小碎块（水印字常与本体断开但颜色偏暖，颜色判据抓不到）
        aw, ah = art.size
        cx0, cy0 = int(aw * 0.75), int(ah * 0.82)
        wpx = art.load()
        seen = bytearray(aw * ah)
        for sy in range(cy0, ah):
            for sx in range(cx0, aw):
                if seen[sy * aw + sx] or wpx[sx, sy][3] == 0:
                    continue
                st = [(sx, sy)]
                seen[sy * aw + sx] = 1
                comp = []
                touch = False
                while st:
                    x, y = st.pop()
                    comp.append((x, y))
                    for dx in (-1, 0, 1):
                        for dy in (-1, 0, 1):
                            nx, ny = x + dx, y + dy
                            if 0 <= nx < aw and 0 <= ny < ah and not seen[ny * aw + nx] and wpx[nx, ny][3] > 0:
                                seen[ny * aw + nx] = 1
                                st.append((nx, ny))
                            elif not (0 <= nx < aw and 0 <= ny < ah):
                                touch = True
                if len(comp) <= 120 and not touch:
                    for x, y in comp:
                        wpx[x, y] = (0, 0, 0, 0)
        cpx = art.load()
        aw, ah = art.size
        for y in range(int(ah * 0.82), ah):
            for x in range(int(aw * 0.75), aw):
                r, g, b, a = cpx[x, y]
                if a == 0:
                    continue
                sat = max(r, g, b) - min(r, g, b)
                lum = 0.3 * r + 0.59 * g + 0.11 * b
                if sat < 25 and lum > 105:
                    cpx[x, y] = (0, 0, 0, 0)
        # 最角落（x>=85%, y>=90%）再放宽一档：水印字与深色袍摆混色后饱和度会略高
        for y in range(int(ah * 0.90), ah):
            for x in range(int(aw * 0.85), aw):
                r, g, b, a = cpx[x, y]
                if a == 0:
                    continue
                sat = max(r, g, b) - min(r, g, b)
                lum = 0.3 * r + 0.59 * g + 0.11 * b
                warm = r >= b - 5 and r > g + 20 and lum > 60
                if (sat < 32 and lum > 40) or warm:
                    cpx[x, y] = (0, 0, 0, 0)

    if args.final_clean:
        art = final_clean(art, grey_lum=args.grey_rim_lum)

    canvas = Image.new("RGBA", (args.canvas, args.canvas), (0, 0, 0, 0))
    ox = (args.canvas - tw) // 2
    oy = (args.canvas - th) // 2
    if args.pixel_grid > 1:
        # 粘贴偏移也要对齐 g，否则逻辑像素块和 0.5 缩采相位错开同样发糊
        ox = ox // args.pixel_grid * args.pixel_grid
        oy = oy // args.pixel_grid * args.pixel_grid
    canvas.alpha_composite(art, (ox, oy))

    name = args.name or f"{args.eid}_hd.png"
    out_path = os.path.join(args.out, name)
    canvas.save(out_path)

    print(f"raw={im.size} cut_px={cut} bbox={bb} content={cw}x{ch}")
    print(f"target_box={box_w:.1f}x{box_h:.1f} k={k:.4f} -> {tw}x{th} on {args.canvas} canvas")
    print(f"meanL={mean_l(canvas):.1f} colors={len(canvas.getcolors(1 << 20) or [])}")
    print(f"saved -> {out_path}")


if __name__ == "__main__":
    main()
