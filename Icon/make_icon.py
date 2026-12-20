# Erzeugt das App-Icon (Icon.iconset). Läuft mit Python + Pillow.
import os
from PIL import Image, ImageDraw, ImageFilter, ImageChops

K = 4                      # Supersampling
N = 1024 * K
def px(v): return int(v * K)

def squircle_mask(size, inset, n=5.0):
    m = Image.new("L", (N, N), 0)
    d = ImageDraw.Draw(m)
    cx = cy = N / 2; r = (N - 2 * px(inset)) / 2
    import math
    pts = []
    for i in range(720):
        t = 2 * math.pi * i / 720
        c, s = math.cos(t), math.sin(t)
        x = cx + r * math.copysign(abs(c) ** (2 / n), c)
        y = cy + r * math.copysign(abs(s) ** (2 / n), s)
        pts.append((x, y))
    d.polygon(pts, fill=255)
    return m

def vgrad(w, h, top, bottom):
    g = Image.new("RGB", (1, h))
    for y in range(h):
        t = y / (h - 1)
        g.putpixel((0, y), tuple(int(top[i] + (bottom[i] - top[i]) * t) for i in range(3)))
    return g.resize((w, h))

canvas = Image.new("RGBA", (N, N), (0, 0, 0, 0))

# Körper
body = squircle_mask(N, 100)
# Schatten
sh = Image.new("L", (N, N), 0); sh.paste(body, (0, px(14)))
sh = sh.filter(ImageFilter.GaussianBlur(px(22)))
shadow = Image.new("RGBA", (N, N), (0, 0, 0, 0)); shadow.putalpha(sh.point(lambda v: int(v * 0.35)))
canvas = Image.alpha_composite(canvas, shadow)

grad = vgrad(N, N, (86, 170, 255), (10, 84, 214)).convert("RGBA")
grad.putalpha(body)
canvas = Image.alpha_composite(canvas, grad)

# feine Lichtkante oben
rim = ImageChops.subtract(body, body.filter(ImageFilter.GaussianBlur(px(2))).transform(
    (N, N), Image.AFFINE, (1, 0, 0, 0, 1, -px(5))))
rimimg = Image.new("RGBA", (N, N), (255, 255, 255, 0)); rimimg.putalpha(rim.point(lambda v: min(255, v * 2) // 3))
canvas = Image.alpha_composite(canvas, rimimg)

# SD-Karte
cw, ch = 430, 560
x0, y0 = (1024 - cw) / 2, (1024 - ch) / 2 + 6
x1, y1 = x0 + cw, y0 + ch
card = Image.new("L", (N, N), 0)
d = ImageDraw.Draw(card)
d.rounded_rectangle([px(x0), px(y0), px(x1), px(y1)], radius=px(44), fill=255)
cut = 130
d.polygon([(px(x1 - cut), px(y0) - 4), (px(x1) + 4, px(y0) - 4), (px(x1) + 4, px(y0 + cut))], fill=0)
# abgeschrägte Kante glätten: Diagonale leicht abrunden
card = card.filter(ImageFilter.GaussianBlur(px(1))).point(lambda v: 255 if v > 127 else 0)

csh = Image.new("L", (N, N), 0); csh.paste(card, (0, px(18)))
csh = csh.filter(ImageFilter.GaussianBlur(px(20)))
cs = Image.new("RGBA", (N, N), (0, 20, 80, 0)); cs.putalpha(csh.point(lambda v: int(v * 0.40)))
canvas = Image.alpha_composite(canvas, cs)

cg = vgrad(N, N, (255, 255, 255), (222, 234, 250)).convert("RGBA"); cg.putalpha(card)
canvas = Image.alpha_composite(canvas, cg)

blue = (22, 106, 232, 255)
dd = ImageDraw.Draw(canvas)
# Kontakte oben
cx0 = x0 + 62
for i in range(5):
    sx = cx0 + i * 52
    dd.rounded_rectangle([px(sx), px(y0 + 34), px(sx + 30), px(y0 + 112)], radius=px(8), fill=(22, 106, 232, 255))
# Pfeil nach unten + Ablage
cx = 1024 / 2 - 8 + 8
ay = y0 + 175
shaft_w, head_w = 74, 190
dd.rounded_rectangle([px(cx - shaft_w / 2), px(ay), px(cx + shaft_w / 2), px(ay + 150)], radius=px(10), fill=blue)
dd.polygon([(px(cx - head_w / 2), px(ay + 120)), (px(cx + head_w / 2), px(ay + 120)), (px(cx), px(ay + 222))], fill=blue)
dd.rounded_rectangle([px(cx - 100), px(ay + 250), px(cx + 100), px(ay + 280)], radius=px(15), fill=blue)

icon = canvas.resize((1024, 1024), Image.LANCZOS)
out = os.path.join(os.path.dirname(__file__), "Icon.iconset")
os.makedirs(out, exist_ok=True)
icon.save(os.path.join(os.path.dirname(__file__), "icon_1024.png"))
for base in (16, 32, 128, 256, 512):
    icon.resize((base, base), Image.LANCZOS).save(f"{out}/icon_{base}x{base}.png")
    icon.resize((base * 2, base * 2), Image.LANCZOS).save(f"{out}/icon_{base}x{base}@2x.png")
print("ok")
