from pathlib import Path
from PIL import Image, ImageDraw, ImageFont, ImageFilter

ROOT = Path(__file__).resolve().parents[1]
OUT = ROOT / "docs" / "mockups" / "loadout_battle_2026-12-11"
OUT.mkdir(parents=True, exist_ok=True)
W, H = 480, 270
FONT_PATH = ROOT / "assets/fonts/VonwaonBitmap-12px.ttf"
C = {
    "ink": "#0b0b11", "panel": "#14131b", "panel2": "#1c1922", "line": "#55412e",
    "gold": "#c4a46a", "bright": "#f0d69a", "text": "#ded5c1", "muted": "#8d8790",
    "green": "#83b58d", "red": "#ce705e", "fire": "#e78750", "ice": "#83b4c8",
    "blue": "#769fbd", "common": "#aaa59b", "uncommon": "#80ae89", "rare": "#829ed2",
}
_fonts = {}
_images = {}


def font(size=12):
    if size not in _fonts:
        _fonts[size] = ImageFont.truetype(str(FONT_PATH), size)
    return _fonts[size]


def image(path):
    if path not in _images:
        _images[path] = Image.open(ROOT / path).convert("RGBA")
    return _images[path]


def text(draw, xy, value, size=12, fill=None, anchor="la"):
    draw.text(xy, value, font=font(size), fill=fill or C["text"], anchor=anchor)


def panel(draw, box, fill=None, line=None, accent=False):
    x0, y0, x1, y1 = box
    draw.rectangle(box, fill=fill or C["panel"], outline=line or C["line"])
    color = C["gold"] if accent else C["line"]
    for x, sx in ((x0, 1), (x1, -1)):
        for y, sy in ((y0, 1), (y1, -1)):
            draw.line((x, y, x + 5 * sx, y), fill=color)
            draw.line((x, y, x, y + 5 * sy), fill=color)
            draw.point((x + 2 * sx, y + 2 * sy), fill=color)


def rule(draw, x0, y, x1):
    draw.line((x0, y, x1, y), fill=C["line"])
    cx = (x0 + x1) // 2
    draw.polygon(((cx, y - 2), (cx + 2, y), (cx, y + 2), (cx - 2, y)), fill=C["gold"])


def paste_icon(canvas, path, box):
    x0, y0, x1, y1 = map(int, box)
    icon = image(path)
    scale = max(1, min((x1 - x0) // icon.width, (y1 - y0) // icon.height))
    icon = icon.resize((icon.width * scale, icon.height * scale), Image.Resampling.NEAREST)
    canvas.alpha_composite(icon, ((x0 + x1 - icon.width) // 2, (y0 + y1 - icon.height) // 2))


def background():
    bg = image("assets/bg/act1_bg.png").resize((W, H), Image.Resampling.NEAREST)
    shade = Image.new("RGBA", (W, H), (5, 5, 11, 155))
    return Image.alpha_composite(bg, shade)


def icon_slot(canvas, draw, box, icon_path, name, selected=True, badge=""):
    panel(draw, box, C["panel2"], C["gold"] if selected else C["line"], selected)
    x0, y0, x1, y1 = box
    paste_icon(canvas, icon_path, (x0 + 4, y0 + 3, x1 - 4, y1 - 14))
    text(draw, ((x0 + x1) // 2, y1 - 4), name, 10, C["bright"] if selected else C["muted"], "ms")
    if badge:
        text(draw, (x1 - 3, y0 + 2), badge, 9, C["green"], "ra")


def weapon_card(canvas, draw, box, name, rarity, icon_path, equipped=False, focus=False):
    border = C["bright"] if focus else C["green"] if equipped else C["line"]
    panel(draw, box, "#191720", border, focus or equipped)
    x0, y0, x1, y1 = box
    text(draw, (x0 + 5, y0 + 5), rarity, 9, C["rare"] if rarity == "稀有" else C["uncommon"] if rarity == "优良" else C["common"])
    if equipped:
        draw.rectangle((x1 - 20, y0 + 3, x1 - 4, y0 + 14), fill="#26372d")
        text(draw, (x1 - 12, y0 + 5), "已带", 9, C["green"], "ma")
    paste_icon(canvas, icon_path, (x0 + 29, y0 + 13, x1 - 29, y0 + 49))
    text(draw, ((x0 + x1) // 2, y1 - 14), name, 12, C["text"], "ms")
    text(draw, ((x0 + x1) // 2, y1 - 4), "点击查看 · 再点卸下" if equipped else "点击装备", 8, C["muted"], "ms")


def make_loadout():
    im = background()
    d = ImageDraw.Draw(im)
    d.rectangle((0, 0, W, 29), fill="#0d0c13ee")
    d.line((8, 28, 472, 28), fill=C["gold"])
    text(d, (10, 6), "SEEK DEAD", 17, C["bright"])
    text(d, (114, 9), "远征整备", 13)
    text(d, (204, 10), "ACT I  /  灰烬回廊", 10, C["muted"])
    text(d, (468, 9), "生涯  ·  图鉴  ·  设置", 10, C["muted"], "ra")

    panel(d, (7, 36, 113, 225), "#111119ee")
    text(d, (15, 43), "出发携带", 13, C["bright"])
    text(d, (105, 46), "05 件", 9, C["muted"], "ra")
    text(d, (15, 64), "武器", 10, C["muted"])
    text(d, (104, 64), "2 / 2", 10, C["gold"], "ra")
    icon_slot(im, d, (14, 78, 56, 126), "assets/icons/symbols/iron_slash.png", "铁剑")
    icon_slot(im, d, (62, 78, 104, 126), "assets/icons/24/fire_sword.png", "火焰剑", True, "✓")
    text(d, (15, 133), "技能 / 护符", 10, C["muted"])
    icon_slot(im, d, (14, 146, 56, 190), "assets/icons/items/icon_recovery.png", "治疗术")
    icon_slot(im, d, (62, 146, 104, 190), "assets/icons/items/icon_guard_charm.png", "守备")
    text(d, (15, 198), "道具", 10, C["muted"])
    paste_icon(im, "assets/icons/items/icon_heal_potion.png", (40, 194, 60, 216))
    text(d, (66, 202), "治疗药剂 ×1", 10, C["text"], "lm")

    panel(d, (120, 36, 318, 225), "#111119ee")
    tabs = ((126, "武器", True), (172, "技能", False), (218, "护符", False), (264, "道具", False))
    for x, label, active in tabs:
        d.rectangle((x, 42, x + 40, 57), fill="#352b25" if active else C["panel"])
        text(d, (x + 20, 48), label, 10, C["bright"] if active else C["muted"], "ma")
    text(d, (310, 69), "收藏 04", 9, C["muted"], "ra")
    weapon_card(im, d, (126, 65, 217, 139), "铁剑", "普通", "assets/icons/symbols/iron_slash.png", True)
    weapon_card(im, d, (222, 65, 313, 139), "火焰剑", "稀有", "assets/icons/24/fire_sword.png", True, True)
    weapon_card(im, d, (126, 144, 217, 218), "战斧", "优良", "assets/icons/24/battle_axe.png")
    weapon_card(im, d, (222, 144, 313, 218), "霜晶法杖", "稀有", "assets/icons/symbols/frost_slash.png")

    panel(d, (325, 36, 473, 225), "#111119ee")
    text(d, (333, 43), "装备详情", 11, C["muted"])
    text(d, (465, 43), "稀有", 10, C["rare"], "ra")
    paste_icon(im, "assets/icons/24/fire_sword.png", (333, 57, 371, 93))
    text(d, (379, 60), "火焰剑", 15, C["bright"])
    text(d, (379, 80), "火系 · 中型近战", 9, C["fire"])
    text(d, (334, 101), "基础攻击 18     命中 88%", 10)
    text(d, (334, 115), "命中后 50% 灼烧 · 每轮至多一次", 9, C["muted"])
    rule(d, 333, 130, 465)
    text(d, (334, 136), "转轮符号", 10, C["gold"])
    paste_icon(im, "assets/icons/24/shield.png", (334, 150, 352, 168))
    text(d, (357, 157), "余烬壁垒  5", 10, C["blue"], "lm")
    paste_icon(im, "assets/icons/symbols/fire_slash.png", (409, 150, 427, 168))
    text(d, (432, 157), "火斩  3", 10, C["fire"], "lm")
    d.rectangle((332, 174, 466, 217), fill="#211c20", outline=C["gold"])
    text(d, (338, 179), "当前可触发组合  T03", 9, C["gold"])
    for x, path, label in ((342, "assets/icons/symbols/heal.png", "治疗"), (387, "assets/icons/symbols/fire_slash.png", "武器"), (432, "assets/icons/symbols/iron_slash.png", "武器")):
        d.rectangle((x, 191, x + 24, 211), fill=C["ink"], outline=C["line"])
        paste_icon(im, path, (x + 3, 191, x + 21, 207))
        text(d, (x + 12, 213), label, 8, C["muted"], "ms")
    text(d, (378, 199), "+", 12, C["gold"], "mm")
    text(d, (423, 199), "+", 12, C["gold"], "mm")

    d.rectangle((0, 232, W, H), fill="#0d0c13f5")
    d.line((8, 232, 472, 232), fill=C["gold"])
    text(d, (10, 240), "点击卡牌装备 / 卸下    切换类别查看收藏", 10, C["muted"])
    text(d, (10, 255), "初始恢复与防御齐备 · 可在出发前自由调整", 9, C["green"])
    d.rectangle((281, 239, 371, 262), fill=C["panel2"], outline=C["line"])
    text(d, (326, 249), "重置默认", 11, C["muted"], "mm")
    d.rectangle((378, 237, 471, 263), fill="#493325", outline=C["bright"], width=2)
    text(d, (424, 248), "确认出发  ▶", 13, C["bright"], "mm")
    return im


def health_bar(draw, box, current, maximum, color, shield=0):
    x0, y0, x1, y1 = box
    draw.rectangle(box, fill=C["ink"], outline=C["line"])
    draw.rectangle((x0 + 1, y0 + 1, x0 + 1 + (x1 - x0 - 2) * current / maximum, y1 - 1), fill=color)
    if shield:
        draw.rectangle((x1 - 14, y0 + 1, x1 - 1, y1 - 1), fill=C["blue"])


def make_battle():
    im = image("assets/bg/act1_bg.png").resize((W, H), Image.Resampling.NEAREST)
    im = Image.alpha_composite(im, Image.new("RGBA", (W, H), (6, 6, 13, 48)))
    d = ImageDraw.Draw(im)
    d.rectangle((0, 0, W, 24), fill="#0d0c13ed")
    d.line((6, 23, 474, 23), fill=C["gold"])
    text(d, (8, 5), "SEEK DEAD", 13, C["bright"])
    text(d, (91, 7), "ACT I · 普通战斗 01", 10)
    text(d, (240, 7), "回合 03", 11, C["bright"], "ma")
    paste_icon(im, "assets/icons/24/gold.png", (410, 3, 426, 19))
    text(d, (432, 8), "25", 11, C["gold"], "lm")
    text(d, (471, 8), "ESC", 9, C["muted"], "ra")

    panel(d, (6, 31, 115, 86), "#111119d9")
    text(d, (13, 37), "巡夜人", 12, C["bright"])
    text(d, (106, 39), "LV.01", 9, C["muted"], "ra")
    paste_icon(im, "assets/icons/24/hp.png", (13, 54, 27, 68))
    text(d, (31, 59), "82 / 110", 11, C["text"], "lm")
    paste_icon(im, "assets/icons/24/shield.png", (78, 54, 91, 67))
    text(d, (95, 59), "12", 10, C["blue"], "lm")
    text(d, (13, 74), "状态  正常", 9, C["muted"])

    panel(d, (365, 31, 474, 112), "#111119df", C["line"])
    text(d, (373, 38), "重锤蛮兵", 13, C["bright"])
    text(d, (466, 40), "普通", 9, C["muted"], "ra")
    text(d, (373, 60), "无元素 · 重击循环", 9, C["muted"])
    rule(d, 373, 75, 466)
    text(d, (373, 82), "下一意图", 9, C["red"])
    paste_icon(im, "assets/icons/symbols/iron_slash.png", (421, 79, 438, 96))
    text(d, (443, 88), "重击 18", 11, C["red"], "lm")
    text(d, (373, 101), "首拍重击 · 之后每3拍", 8, C["muted"])

    d.ellipse((66, 150, 141, 159), fill="#050509b0")
    paste_icon(im, "assets/knight/knight1.png", (67, 83, 139, 155))
    text(d, (103, 77), "巡夜人", 9, C["muted"], "ms")
    health_bar(d, (64, 161, 144, 169), 82, 110, C["green"], 12)
    text(d, (104, 174), "82 / 110    ◇ 12", 9, C["text"], "ms")

    d.ellipse((236, 151, 349, 163), fill="#050509b0")
    paste_icon(im, "assets/characters/a1_brute_none/idle_01_hd.png", (235, 51, 350, 166))
    text(d, (292, 43), "重锤蛮兵", 11, C["bright"], "ms")
    health_bar(d, (238, 165, 348, 173), 164, 220, C["red"])
    text(d, (293, 178), "164 / 220", 9, C["text"], "ms")
    d.rectangle((247, 123, 264, 141), fill="#321c1ddd", outline=C["red"])
    text(d, (255, 132), "灼2", 8, C["fire"], "mm")

    panel(d, (6, 190, 128, 258), "#111119f2")
    text(d, (13, 195), "装备", 10, C["gold"])
    text(d, (120, 196), "2+1+1", 8, C["muted"], "ra")
    icon_slot(im, d, (12, 208, 48, 246), "assets/icons/symbols/iron_slash.png", "铁剑")
    icon_slot(im, d, (51, 208, 87, 246), "assets/icons/24/fire_sword.png", "火焰剑", True, "✓")
    icon_slot(im, d, (90, 208, 121, 246), "assets/icons/items/icon_recovery.png", "治疗", True)
    text(d, (14, 251), "护符：守备 · 每回合护盾", 8, C["blue"])

    panel(d, (135, 184, 345, 258), "#111119f5", C["gold"], True)
    text(d, (143, 189), "T03  恢复术式", 11, C["bright"])
    text(d, (337, 191), "组合已触发", 9, C["green"], "ra")
    cells = ((142, "assets/icons/symbols/heal.png", "治疗术", "技能"), (209, "assets/icons/symbols/fire_slash.png", "火斩", "火焰剑"), (276, "assets/icons/symbols/iron_slash.png", "铁斩", "铁剑"))
    for x, path, name, source in cells:
        d.rectangle((x, 204, x + 61, 239), fill="#211c20", outline=C["gold"])
        paste_icon(im, path, (x + 18, 204, x + 43, 229))
        text(d, (x + 30, 230), name, 8, C["text"], "ms")
        text(d, (x + 30, 239), source, 7, C["muted"], "ms")
    text(d, (240, 247), "治疗 ×1.25  ·  三张落线牌正常结算", 9, C["green"], "ms")

    panel(d, (352, 190, 474, 258), "#111119f2")
    text(d, (359, 195), "腰带", 10, C["gold"])
    icon_slot(im, d, (358, 208, 397, 247), "assets/icons/items/icon_heal_potion.png", "药剂", True, "1")
    d.rectangle((403, 208, 467, 229), fill=C["panel2"], outline=C["line"])
    text(d, (435, 217), "组合图鉴", 10, C["muted"], "mm")
    d.rectangle((403, 233, 467, 251), fill="#493325", outline=C["bright"])
    text(d, (435, 241), "SPIN  空格", 11, C["bright"], "mm")

    text(d, (8, 263), "点击转轮格单独停轮", 8, C["muted"], "ls")
    text(d, (472, 263), "视觉功能稿 · 480×270", 8, C["muted"], "rs")
    return im


def save(im, name):
    im.convert("RGB").save(OUT / f"{name}_480.png")
    im.resize((W * 3, H * 3), Image.Resampling.NEAREST).convert("RGB").save(OUT / f"{name}_1440.png")


if __name__ == "__main__":
    save(make_loadout(), "01_loadout")
    save(make_battle(), "02_battle")
    print(f"Saved mockups to {OUT}")
