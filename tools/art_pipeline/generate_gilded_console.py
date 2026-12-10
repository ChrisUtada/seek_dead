from pathlib import Path

from PIL import Image, ImageDraw

ROOT = Path(__file__).resolve().parents[2]
OUT = ROOT / "assets" / "ui" / "gilded_console"
OUT.mkdir(parents=True, exist_ok=True)

PALETTE = {
    "shadow": (8, 5, 11, 220),
    "outline": "#0e0912",
    "deep": "#17101b",
    "plum": "#251624",
    "plum_light": "#301b2b",
    "gold_dark": "#69432b",
    "gold_mid": "#a66f39",
    "gold": "#d9ad55",
    "gold_light": "#f2d888",
    "inner": "#100b15",
}


def corner(draw: ImageDraw.ImageDraw, x: int, y: int, sx: int, sy: int) -> None:
    def p(px: int, py: int) -> tuple[int, int]:
        return x + sx * px, y + sy * py

    draw.line([p(0, 9), p(0, 0), p(9, 0)], fill=PALETTE["gold"], width=1)
    draw.line([p(2, 8), p(2, 2), p(8, 2)], fill=PALETTE["gold_mid"], width=1)
    draw.line([p(4, 7), p(4, 4), p(7, 4)], fill=PALETTE["gold_light"], width=1)
    cx, cy = p(5, 5)
    draw.polygon([(cx, cy - 2 * sy), (cx + 2 * sx, cy), (cx, cy + 2 * sy), (cx - 2 * sx, cy)], fill=PALETTE["gold_dark"])
    draw.point((cx, cy), fill=PALETTE["gold_light"])


def make_frame() -> None:
    image = Image.new("RGBA", (64, 44), (0, 0, 0, 0))
    draw = ImageDraw.Draw(image)
    draw.rounded_rectangle((3, 4, 62, 43), radius=3, fill=PALETTE["shadow"])
    draw.rectangle((1, 0, 62, 41), fill=PALETTE["outline"])
    draw.rectangle((1, 1, 62, 40), outline=PALETTE["gold_dark"], width=1)
    draw.rectangle((2, 2, 61, 39), outline=PALETTE["gold"], width=1)
    draw.line((5, 1, 58, 1), fill=PALETTE["gold_light"])
    draw.line((4, 3, 59, 3), fill=PALETTE["gold_mid"])
    draw.rectangle((4, 4, 59, 37), fill=PALETTE["plum"])
    draw.line((5, 5, 58, 5), fill=PALETTE["plum_light"])
    draw.line((5, 6, 58, 6), fill=PALETTE["inner"])
    draw.line((6, 8, 57, 8), fill="#2c1928")
    draw.line((6, 33, 57, 33), fill="#1c111d")
    draw.line((5, 36, 58, 36), fill=PALETTE["inner"])
    draw.line((5, 37, 58, 37), fill=PALETTE["gold_dark"])
    draw.line((5, 39, 58, 39), fill=PALETTE["gold_mid"])
    draw.line((7, 40, 56, 40), fill=PALETTE["gold"])
    for y, color in [(12, "#2b1827"), (20, "#291725"), (28, "#2a1826")]:
        draw.line((12, y, 51, y), fill=color)
    for x, y in [(18, 16), (37, 11), (46, 25), (27, 30), (53, 18)]:
        draw.point((x, y), fill="#3a2131")
    corner(draw, 2, 2, 1, 1)
    corner(draw, 61, 2, -1, 1)
    corner(draw, 2, 38, 1, -1)
    corner(draw, 61, 38, -1, -1)
    image.save(OUT / "bottom_console_frame.png")


def make_flourish() -> None:
    image = Image.new("RGBA", (28, 14), (0, 0, 0, 0))
    draw = ImageDraw.Draw(image)
    draw.line([(0, 8), (7, 8), (10, 5), (14, 2), (18, 5), (21, 8), (27, 8)], fill=PALETTE["outline"], width=3)
    draw.line([(0, 6), (7, 6), (10, 3), (14, 0), (18, 3), (21, 6), (27, 6)], fill=PALETTE["gold_dark"], width=1)
    draw.line([(0, 7), (8, 7), (11, 4), (14, 2), (17, 4), (20, 7), (27, 7)], fill=PALETTE["gold"], width=1)
    draw.line([(2, 9), (8, 9), (11, 7), (14, 5), (17, 7), (20, 9), (25, 9)], fill=PALETTE["gold_mid"], width=1)
    draw.polygon([(14, 3), (18, 7), (14, 12), (10, 7)], fill=PALETTE["gold_dark"])
    draw.polygon([(14, 4), (17, 7), (14, 10), (11, 7)], fill=PALETTE["gold"])
    draw.polygon([(14, 5), (16, 7), (14, 8), (12, 7)], fill=PALETTE["gold_light"])
    draw.point((3, 6), fill=PALETTE["gold_light"])
    draw.point((24, 6), fill=PALETTE["gold_light"])
    image.save(OUT / "console_flourish.png")


def make_equipment_slot() -> None:
    image = Image.new("RGBA", (28, 28), (0, 0, 0, 0))
    draw = ImageDraw.Draw(image)
    draw.rectangle((2, 3, 27, 27), fill=PALETTE["shadow"])
    draw.rectangle((0, 0, 26, 26), fill=PALETTE["outline"])
    draw.rectangle((0, 0, 26, 26), outline=PALETTE["gold_dark"])
    draw.rectangle((1, 1, 25, 25), outline=PALETTE["gold_mid"])
    draw.line((3, 1, 22, 1), fill=PALETTE["gold"])
    draw.rectangle((3, 3, 23, 24), fill=PALETTE["plum"])
    draw.rectangle((4, 4, 22, 23), outline=PALETTE["inner"])
    draw.line((5, 5, 21, 5), fill=PALETTE["plum_light"])
    draw.line((5, 22, 21, 22), fill="#1b111c")
    for x, y, sx, sy in [(1, 1, 1, 1), (25, 1, -1, 1), (1, 25, 1, -1), (25, 25, -1, -1)]:
        draw.line([(x, y + 3 * sy), (x, y), (x + 3 * sx, y)], fill=PALETTE["gold"])
        draw.point((x + 2 * sx, y + 2 * sy), fill=PALETTE["gold_light"])
    image.save(OUT / "equipment_slot.png")


def make_reel_housing() -> None:
    image = Image.new("RGBA", (128, 56), (0, 0, 0, 0))
    draw = ImageDraw.Draw(image)
    draw.rectangle((4, 5, 127, 55), fill=PALETTE["shadow"])
    draw.rectangle((0, 0, 126, 53), fill=PALETTE["outline"])
    draw.rectangle((1, 1, 125, 52), outline=PALETTE["gold_dark"], width=1)
    draw.rectangle((2, 2, 124, 51), outline=PALETTE["gold"], width=1)
    draw.line((8, 1, 117, 1), fill=PALETTE["gold_light"])
    draw.line((7, 3, 118, 3), fill=PALETTE["gold_mid"])
    draw.rectangle((4, 4, 122, 49), fill=PALETTE["deep"])
    draw.line((5, 4, 121, 4), fill=PALETTE["gold_light"])
    draw.line((5, 50, 121, 50), fill=PALETTE["gold_dark"])
    draw.line((8, 52, 117, 52), fill=PALETTE["gold_mid"])
    corner(draw, 2, 2, 1, 1)
    corner(draw, 124, 2, -1, 1)
    corner(draw, 2, 50, 1, -1)
    corner(draw, 124, 50, -1, -1)
    for x in (3, 123):
        draw.line((x, 14, x, 37), fill=PALETTE["gold_mid"])
        draw.point((x, 25), fill=PALETTE["gold_light"])
    image.save(OUT / "reel_housing.png")


def make_reel_strip() -> None:
    image = Image.new("RGBA", (40, 48), (0, 0, 0, 0))
    draw = ImageDraw.Draw(image)
    draw.rectangle((0, 0, 39, 47), fill="#3c2830")
    draw.rectangle((1, 0, 38, 47), fill="#8c6b50")
    draw.rectangle((2, 0, 37, 47), fill="#dfc7a2")
    for y, color in [
        (0, "#b89775"), (1, "#d8bd98"), (2, "#ead8b5"), (3, "#e7d3b0"),
        (43, "#dfc7a2"), (44, "#d7bc96"), (45, "#c8a983"), (46, "#aa8464"), (47, "#755441"),
    ]:
        draw.line((2, y, 37, y), fill=color)
    draw.line((2, 3, 2, 43), fill="#f0dfbc")
    draw.line((37, 3, 37, 43), fill="#b99776")
    for x, y, color in [(7, 8, "#dfcaa7"), (29, 5, "#e9d5b1"), (12, 21, "#dbc29e"), (32, 31, "#d7bd98"), (18, 39, "#e5d0ac")]:
        draw.point((x, y), fill=color)
    image.save(OUT / "reel_strip.png")


def make_large_reel_example() -> None:
    housing = Image.new("RGBA", (140, 64), (0, 0, 0, 0))
    draw = ImageDraw.Draw(housing)
    draw.rectangle((4, 5, 139, 63), fill=PALETTE["shadow"])
    draw.rectangle((0, 0, 138, 61), fill=PALETTE["outline"])
    draw.rectangle((1, 1, 137, 60), outline=PALETTE["gold_dark"])
    draw.rectangle((2, 2, 136, 59), outline=PALETTE["gold"])
    draw.line((8, 1, 129, 1), fill=PALETTE["gold_light"])
    draw.line((7, 3, 130, 3), fill=PALETTE["gold_mid"])
    draw.rectangle((4, 4, 134, 57), fill=PALETTE["deep"])
    draw.line((5, 4, 133, 4), fill=PALETTE["gold_light"])
    draw.line((5, 58, 133, 58), fill=PALETTE["gold_dark"])
    draw.line((8, 60, 129, 60), fill=PALETTE["gold_mid"])
    corner(draw, 2, 2, 1, 1)
    corner(draw, 136, 2, -1, 1)
    corner(draw, 2, 58, 1, -1)
    corner(draw, 136, 58, -1, -1)
    housing.save(OUT / "reel_housing_large.png")

    strip = Image.new("RGBA", (44, 56), (0, 0, 0, 0))
    draw = ImageDraw.Draw(strip)
    draw.rectangle((0, 0, 43, 55), fill="#3c2830")
    draw.rectangle((1, 0, 42, 55), fill="#8c6b50")
    draw.rectangle((2, 0, 41, 55), fill="#dfc7a2")
    for y, color in [(0, "#b89775"), (1, "#d8bd98"), (2, "#ead8b5"), (3, "#e7d3b0"), (51, "#dfc7a2"), (52, "#d7bc96"), (53, "#c8a983"), (54, "#aa8464"), (55, "#755441")]:
        draw.line((2, y, 41, y), fill=color)
    draw.line((2, 3, 2, 50), fill="#f0dfbc")
    draw.line((41, 3, 41, 50), fill="#b99776")
    for x, y, color in [(7, 8, "#dfcaa7"), (34, 5, "#e9d5b1"), (12, 27, "#dbc29e"), (36, 39, "#d7bd98"), (18, 47, "#e5d0ac")]:
        draw.point((x, y), fill=color)
    strip.save(OUT / "reel_strip_large.png")


def make_mid_reel_example() -> None:
    housing = Image.new("RGBA", (134, 64), (0, 0, 0, 0))
    draw = ImageDraw.Draw(housing)
    draw.rectangle((4, 5, 133, 63), fill=PALETTE["shadow"])
    draw.rectangle((0, 0, 132, 61), fill=PALETTE["outline"])
    draw.rectangle((1, 1, 131, 60), outline=PALETTE["gold_dark"])
    draw.rectangle((2, 2, 130, 59), outline=PALETTE["gold"])
    draw.line((8, 1, 123, 1), fill=PALETTE["gold_light"])
    draw.line((7, 3, 124, 3), fill=PALETTE["gold_mid"])
    draw.rectangle((4, 4, 128, 57), fill=PALETTE["deep"])
    draw.line((5, 4, 127, 4), fill=PALETTE["gold_light"])
    draw.line((5, 58, 127, 58), fill=PALETTE["gold_dark"])
    draw.line((8, 60, 123, 60), fill=PALETTE["gold_mid"])
    corner(draw, 2, 2, 1, 1)
    corner(draw, 130, 2, -1, 1)
    corner(draw, 2, 58, 1, -1)
    corner(draw, 130, 58, -1, -1)
    housing.save(OUT / "reel_housing_mid.png")

    strip = Image.new("RGBA", (42, 56), (0, 0, 0, 0))
    draw = ImageDraw.Draw(strip)
    draw.rectangle((0, 0, 41, 55), fill="#352a2d")
    draw.rectangle((1, 0, 40, 55), fill="#6d574c")
    draw.rectangle((2, 0, 39, 55), fill="#a58f78")
    for y, color in [(0, "#796456"), (1, "#927b67"), (2, "#b09a81"), (3, "#a58f78"), (51, "#9a826c"), (52, "#8a715f"), (53, "#796456"), (54, "#624c43"), (55, "#453538")]:
        draw.line((2, y, 39, y), fill=color)
    draw.line((2, 3, 2, 50), fill="#b6a088")
    draw.line((39, 3, 39, 50), fill="#796456")
    for x, y, color in [(7, 8, "#aa947c"), (32, 5, "#b19b82"), (12, 27, "#9f8871"), (34, 39, "#967e69"), (18, 47, "#ac957c")]:
        draw.point((x, y), fill=color)
    strip.save(OUT / "reel_strip_mid.png")


def make_compact_reel_example() -> None:
    housing = Image.new("RGBA", (128, 64), (0, 0, 0, 0))
    draw = ImageDraw.Draw(housing)
    draw.rectangle((4, 5, 127, 63), fill=PALETTE["shadow"])
    draw.rectangle((0, 0, 126, 61), fill=PALETTE["outline"])
    draw.rectangle((1, 1, 125, 60), outline=PALETTE["gold_dark"])
    draw.rectangle((2, 2, 124, 59), outline=PALETTE["gold"])
    draw.line((8, 1, 117, 1), fill=PALETTE["gold_light"])
    draw.line((7, 3, 118, 3), fill=PALETTE["gold_mid"])
    draw.rectangle((4, 4, 122, 57), fill=PALETTE["deep"])
    draw.line((5, 4, 121, 4), fill=PALETTE["gold_light"])
    draw.line((5, 58, 121, 58), fill=PALETTE["gold_dark"])
    draw.line((8, 60, 117, 60), fill=PALETTE["gold_mid"])
    corner(draw, 2, 2, 1, 1)
    corner(draw, 124, 2, -1, 1)
    corner(draw, 2, 58, 1, -1)
    corner(draw, 124, 58, -1, -1)
    housing.save(OUT / "reel_housing_compact.png")

    strip = Image.new("RGBA", (40, 56), (0, 0, 0, 0))
    draw = ImageDraw.Draw(strip)
    draw.rectangle((0, 0, 39, 55), fill="#352a2d")
    draw.rectangle((1, 0, 38, 55), fill="#6d574c")
    draw.rectangle((2, 0, 37, 55), fill="#a58f78")
    for y, color in [(0, "#796456"), (1, "#927b67"), (2, "#b09a81"), (3, "#a58f78"), (51, "#9a826c"), (52, "#8a715f"), (53, "#796456"), (54, "#624c43"), (55, "#453538")]:
        draw.line((2, y, 37, y), fill=color)
    draw.line((2, 3, 2, 50), fill="#b6a088")
    draw.line((37, 3, 37, 50), fill="#796456")
    for x, y, color in [(7, 8, "#aa947c"), (30, 5, "#b19b82"), (12, 27, "#9f8871"), (32, 39, "#967e69"), (18, 47, "#ac957c")]:
        draw.point((x, y), fill=color)
    strip.save(OUT / "reel_strip_compact.png")


def make_flat_reel_example() -> None:
    housing = Image.new("RGBA", (140, 56), (0, 0, 0, 0))
    draw = ImageDraw.Draw(housing)
    draw.rectangle((4, 5, 139, 55), fill=PALETTE["shadow"])
    draw.rectangle((0, 0, 138, 53), fill=PALETTE["outline"])
    draw.rectangle((1, 1, 137, 52), outline=PALETTE["gold_dark"])
    draw.rectangle((2, 2, 136, 51), outline=PALETTE["gold"])
    draw.line((8, 1, 129, 1), fill=PALETTE["gold_light"])
    draw.line((7, 3, 130, 3), fill=PALETTE["gold_mid"])
    draw.rectangle((4, 4, 134, 49), fill=PALETTE["deep"])
    draw.line((5, 4, 133, 4), fill=PALETTE["gold_light"])
    draw.line((5, 50, 133, 50), fill=PALETTE["gold_dark"])
    draw.line((8, 52, 129, 52), fill=PALETTE["gold_mid"])
    corner(draw, 2, 2, 1, 1)
    corner(draw, 136, 2, -1, 1)
    corner(draw, 2, 50, 1, -1)
    corner(draw, 136, 50, -1, -1)
    housing.save(OUT / "reel_housing_flat.png")

    strip = Image.new("RGBA", (44, 48), (0, 0, 0, 0))
    draw = ImageDraw.Draw(strip)
    draw.rectangle((0, 0, 43, 47), fill="#352a2d")
    draw.rectangle((1, 0, 42, 47), fill="#6d574c")
    draw.rectangle((2, 0, 41, 47), fill="#a58f78")
    for y, color in [(0, "#796456"), (1, "#927b67"), (2, "#b09a81"), (3, "#a58f78"), (43, "#9a826c"), (44, "#8a715f"), (45, "#796456"), (46, "#624c43"), (47, "#453538")]:
        draw.line((2, y, 41, y), fill=color)
    draw.line((2, 3, 2, 42), fill="#b6a088")
    draw.line((41, 3, 41, 42), fill="#796456")
    for x, y, color in [(7, 8, "#aa947c"), (34, 5, "#b19b82"), (12, 23, "#9f8871"), (36, 33, "#967e69"), (18, 39, "#ac957c")]:
        draw.point((x, y), fill=color)
    strip.save(OUT / "reel_strip_flat.png")


def make_clean_reel_strip() -> None:
    strip = Image.new("RGBA", (44, 48), (0, 0, 0, 0))
    draw = ImageDraw.Draw(strip)
    draw.rectangle((0, 0, 43, 47), fill="#443941")
    draw.rectangle((1, 0, 42, 47), fill="#8e7d70")
    draw.rectangle((2, 0, 41, 47), fill="#c9bba6")
    for y, color in [(0, "#9c8b77"), (1, "#b8a892"), (2, "#ddd2be"), (3, "#c9bba6"), (43, "#bcae99"), (44, "#ac9a85"), (45, "#9c8b77"), (46, "#7e6c60"), (47, "#514249")]:
        draw.line((2, y, 41, y), fill=color)
    draw.line((2, 3, 2, 42), fill="#ddd2be")
    draw.line((41, 3, 41, 42), fill="#9c8b77")
    for x, y, color in [(7, 8, "#cec1ad"), (34, 5, "#d8cbb7"), (12, 23, "#c2b49f"), (36, 33, "#b8a892"), (18, 39, "#d0c3af")]:
        draw.point((x, y), fill=color)
    strip.save(OUT / "reel_strip_clean.png")


def make_spin_buttons() -> None:
    fills = {
        "normal": "#211220",
        "hover": "#351b2a",
        "pressed": "#140c15",
        "disabled": "#19141b",
    }
    for state, fill in fills.items():
        image = Image.new("RGBA", (88, 22), (0, 0, 0, 0))
        draw = ImageDraw.Draw(image)
        enabled = state != "disabled"
        gold = PALETTE["gold"] if enabled else "#625343"
        mid = PALETTE["gold_mid"] if enabled else "#493e36"
        light = PALETTE["gold_light"] if enabled and state == "hover" else (PALETTE["gold"] if enabled else "#5a4b3d")
        draw.rectangle((3, 4, 87, 21), fill=PALETTE["shadow"])
        draw.rectangle((0, 0, 86, 19), fill=PALETTE["outline"])
        draw.rectangle((1, 1, 85, 18), outline=PALETTE["gold_dark"] if enabled else "#352e29")
        draw.rectangle((2, 2, 84, 17), outline=gold)
        draw.line((7, 1, 78, 1), fill=light)
        draw.rectangle((4, 4, 82, 15), fill=fill)
        draw.line((5, 4, 81, 4), fill="#492738" if state == "hover" else "#34202c")
        draw.line((5, 15, 81, 15), fill="#0f0a12")
        draw.line((7, 17, 78, 17), fill=mid)
        for x, y, sx, sy in [(2, 2, 1, 1), (84, 2, -1, 1), (2, 16, 1, -1), (84, 16, -1, -1)]:
            draw.line([(x, y + 4 * sy), (x, y), (x + 4 * sx, y)], fill=gold)
            draw.point((x + 2 * sx, y + 2 * sy), fill=light)
        image.save(OUT / ("spin_%s.png" % state))
    focus = Image.new("RGBA", (88, 22), (0, 0, 0, 0))
    draw = ImageDraw.Draw(focus)
    for x in range(7, 80, 4):
        draw.point((x, 0), fill=PALETTE["gold_light"])
        draw.point((x, 20), fill=PALETTE["gold_light"])
    for y in range(4, 18, 4):
        draw.point((0, y), fill=PALETTE["gold_light"])
        draw.point((87, y), fill=PALETTE["gold_light"])
    focus.save(OUT / "spin_focus.png")


def make_consumable_slots() -> None:
    fills = {"hover": "#382031", "pressed": "#140c15", "disabled": "#19141b"}
    for state, fill in fills.items():
        image = Image.new("RGBA", (28, 28), (0, 0, 0, 0))
        draw = ImageDraw.Draw(image)
        enabled = state != "disabled"
        gold = PALETTE["gold"] if enabled else "#5d5042"
        mid = PALETTE["gold_mid"] if enabled else "#443a32"
        draw.rectangle((2, 3, 27, 27), fill=PALETTE["shadow"])
        draw.rectangle((0, 0, 26, 26), fill=PALETTE["outline"])
        draw.rectangle((0, 0, 26, 26), outline=PALETTE["gold_dark"] if enabled else "#342d28")
        draw.rectangle((1, 1, 25, 25), outline=mid)
        draw.line((3, 1, 22, 1), fill=gold)
        draw.rectangle((3, 3, 23, 24), fill=fill)
        draw.rectangle((4, 4, 22, 23), outline=PALETTE["inner"])
        draw.line((5, 5, 21, 5), fill="#4b2940" if state == "hover" else PALETTE["plum_light"])
        for x, y, sx, sy in [(1, 1, 1, 1), (25, 1, -1, 1), (1, 25, 1, -1), (25, 25, -1, -1)]:
            draw.line([(x, y + 3 * sy), (x, y), (x + 3 * sx, y)], fill=gold)
            draw.point((x + 2 * sx, y + 2 * sy), fill=gold)
        image.save(OUT / ("consumable_%s.png" % state))
    focus = Image.new("RGBA", (28, 28), (0, 0, 0, 0))
    draw = ImageDraw.Draw(focus)
    for x in range(4, 24, 4):
        draw.point((x, 0), fill=PALETTE["gold_light"])
        draw.point((x, 27), fill=PALETTE["gold_light"])
    for y in range(4, 24, 4):
        draw.point((0, y), fill=PALETTE["gold_light"])
        draw.point((27, y), fill=PALETTE["gold_light"])
    focus.save(OUT / "consumable_focus.png")


if __name__ == "__main__":
    make_frame()
    make_flourish()
    make_equipment_slot()
    make_reel_housing()
    make_reel_strip()
    make_large_reel_example()
    make_mid_reel_example()
    make_compact_reel_example()
    make_flat_reel_example()
    make_clean_reel_strip()
    make_spin_buttons()
    make_consumable_slots()
    print(OUT)
