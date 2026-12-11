"""Draw the extension icon (a speaker with an arrow) at 16/32/48/128 px."""
from pathlib import Path
from PIL import Image, ImageDraw

OUT = Path(__file__).resolve().parent.parent / "icons"
OUT.mkdir(exist_ok=True)

def draw(size: int) -> Image.Image:
    s = 512
    img = Image.new("RGBA", (s, s), (0, 0, 0, 0))
    d = ImageDraw.Draw(img)
    d.rounded_rectangle((16, 16, s - 16, s - 16), radius=110, fill=(31, 111, 235, 255))
    white = (255, 255, 255, 255)
    # speaker body + cone
    d.rectangle((96, 200, 170, 312), fill=white)
    d.polygon([(170, 200), (260, 130), (260, 382), (170, 312)], fill=white)
    # routing arrow
    d.line((300, 256, 410, 256), fill=white, width=44)
    d.polygon([(395, 186), (465, 256), (395, 326)], fill=white)
    return img.resize((size, size), Image.LANCZOS)

for n in (16, 32, 48, 128):
    draw(n).save(OUT / f"icon{n}.png")
print("icons:", sorted(p.name for p in OUT.glob("*.png")))
