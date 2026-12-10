from pathlib import Path

from PIL import Image

ROOT = Path(__file__).resolve().parents[2]
OUT = ROOT / "assets" / "ui" / "gilded_console" / "trials"
OUT.mkdir(parents=True, exist_ok=True)


def crisp_icon(source: Path, target_size: int = 32) -> Image.Image:
    image = Image.open(source).convert("RGBA")
    image = image.resize((target_size, target_size), Image.Resampling.NEAREST)
    alpha = image.getchannel("A").point(lambda value: 255 if value >= 128 else 0)
    image.putalpha(alpha)
    return image


for weapon_id in ("fire_sword", "battle_axe"):
    source = ROOT / "assets" / "icons" / "weapons" / "_source" / ("icon_%s_96.png" % weapon_id)
    output = OUT / ("icon_%s_crisp.png" % weapon_id)
    result = crisp_icon(source)
    result.save(output)
    partial_alpha = sum(1 for value in result.getchannel("A").get_flattened_data() if 0 < value < 255)
    print("%s|partial_alpha=%d" % (output.relative_to(ROOT), partial_alpha))

gold = crisp_icon(ROOT / "assets" / "icons" / "16" / "gold.png")
gold.save(OUT / "icon_gold_crisp.png")
print("gold control saved")
