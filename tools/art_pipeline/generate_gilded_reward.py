from pathlib import Path

from PIL import Image, ImageDraw

from generate_gilded_console import PALETTE, corner

ROOT = Path(__file__).resolve().parents[2]
OUT = ROOT / "assets" / "ui" / "gilded_reward"
OUT.mkdir(parents=True, exist_ok=True)


def save_frame(name: str, size: tuple[int, int], selected: bool = False) -> None:
    image = Image.new("RGBA", size, (0, 0, 0, 0))
    draw = ImageDraw.Draw(image)
    w, h = size
    draw.rectangle((3, 4, w - 1, h - 1), fill=PALETTE["shadow"])
    draw.rectangle((0, 0, w - 3, h - 3), fill=PALETTE["outline"])
    if selected:
        draw.rectangle((0, 0, w - 3, h - 3), outline="#8c5c2d", width=1)
        draw.rectangle((1, 1, w - 4, h - 4), outline=PALETTE["gold"], width=1)
        draw.rectangle((2, 2, w - 5, h - 5), outline=PALETTE["gold_light"], width=1)
        draw.rectangle((4, 4, w - 7, h - 7), fill="#251624")
        draw.line((8, 1, w - 11, 1), fill="#fff0aa")
        for x, y, sx, sy in [(1, 1, 1, 1), (w - 4, 1, -1, 1), (1, h - 4, 1, -1), (w - 4, h - 4, -1, -1)]:
            draw.polygon([(x, y + 10 * sy), (x, y), (x + 10 * sx, y), (x + 5 * sx, y + 5 * sy)], fill=PALETTE["gold"])
            draw.line([(x + 2 * sx, y + 7 * sy), (x + 2 * sx, y + 2 * sy), (x + 7 * sx, y + 2 * sy)], fill=PALETTE["gold_light"])
    else:
        draw.rectangle((1, 1, w - 4, h - 4), outline=PALETTE["gold_dark"])
        draw.rectangle((2, 2, w - 5, h - 5), outline=PALETTE["gold_mid"])
        draw.rectangle((4, 4, w - 7, h - 7), fill="#21151f")
        draw.line((8, 1, w - 11, 1), fill=PALETTE["gold"])
        for x, y, sx, sy in [(2, 2, 1, 1), (w - 5, 2, -1, 1), (2, h - 5, 1, -1), (w - 5, h - 5, -1, -1)]:
            corner(draw, x, y, sx, sy)
    image.save(OUT / name)


def make_small_frames() -> None:
    for name, size, relic in [
        ("reward_title.png", (124, 24), False),
        ("reward_icon_frame.png", (36, 36), False),
        ("reward_name_plate.png", (74, 16), False),
        ("reward_rarity_normal.png", (42, 14), False),
        ("reward_rarity_relic.png", (42, 14), True),
    ]:
        image = Image.new("RGBA", size, (0, 0, 0, 0))
        draw = ImageDraw.Draw(image)
        w, h = size
        border = "#9b62c2" if relic else PALETTE["gold_mid"]
        bright = "#d69af0" if relic else PALETTE["gold"]
        draw.rectangle((1, 2, w - 1, h - 1), fill=PALETTE["shadow"])
        draw.rectangle((0, 0, w - 2, h - 2), fill=PALETTE["outline"])
        draw.rectangle((0, 0, w - 2, h - 2), outline=PALETTE["gold_dark"] if not relic else "#5c3577")
        draw.rectangle((1, 1, w - 3, h - 3), outline=border)
        draw.line((4, 1, w - 6, 1), fill=bright)
        draw.rectangle((3, 3, w - 5, h - 5), fill="#251624" if not relic else "#2d1939")
        for x, y in [(2, 2), (w - 4, 2), (2, h - 4), (w - 4, h - 4)]:
            draw.point((x, y), fill=bright)
        image.save(OUT / name)

    divider = Image.new("RGBA", (68, 5), (0, 0, 0, 0))
    draw = ImageDraw.Draw(divider)
    draw.line((0, 2, 28, 2), fill=PALETTE["gold_dark"])
    draw.line((40, 2, 67, 2), fill=PALETTE["gold_dark"])
    draw.polygon([(34, 0), (38, 2), (34, 4), (30, 2)], fill=PALETTE["gold_mid"])
    draw.point((34, 2), fill=PALETTE["gold_light"])
    divider.save(OUT / "reward_divider.png")


if __name__ == "__main__":
    save_frame("reward_card_normal.png", (92, 136))
    save_frame("reward_card_selected.png", (92, 136), True)
    make_small_frames()
    print(OUT)
