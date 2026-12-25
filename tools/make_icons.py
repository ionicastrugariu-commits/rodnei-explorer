"""Desenează iconița aplicației la dimensiunile cerute de Android, iOS și web."""
import pathlib
from PIL import Image, ImageDraw

root = pathlib.Path(__file__).parent.parent
S = 1024
icon = Image.new("RGB", (S, S), (46, 94, 62))
d = ImageDraw.Draw(icon)
d.polygon([(90, 800), (400, 300), (560, 560), (660, 420), (934, 800)], fill=(232, 238, 224))
d.polygon([(400, 300), (310, 446), (380, 500), (430, 440), (492, 450)], fill=(255, 255, 255))
d.line([(150, 890), (380, 850), (560, 900), (874, 850)], fill=(249, 168, 37), width=36, joint="curve")
targets = list(root.glob("android/app/src/main/res/mipmap-*/ic_launcher.png"))
targets += root.glob("ios/Runner/Assets.xcassets/AppIcon.appiconset/*.png")
for path in targets:
    with Image.open(path) as old:
        size = old.size
    icon.resize(size, Image.LANCZOS).save(path)
for size in (180, 192, 512):
    icon.resize((size, size), Image.LANCZOS).save(root / f"web/icons/Icon-{size}.png")
