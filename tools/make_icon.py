"""Writes src/estrato.ico from the drawing in src/estrato.svg.

The geometry and colors below are the ones of src/estrato.svg (Pillow does
not read SVG): change both together. Each size is drawn 8x larger and
reduced with LANCZOS. Entries up to 128 px are 32-bit BMP (DIB); only 256
is PNG, the Windows convention (the LCL reads a PNG entry only at 256 px,
and stops with "Bitmap with unknown compression" otherwise).

Needs Python 3 and Pillow. Not part of the build: run it by hand after
changing the icon, then rebuild the app so estrato.res picks it up.

Usage: python tools/make_icon.py [preview-folder]
  preview-folder (optional): also writes one PNG per size and a sheet.png
"""
import io
import os
import struct
import sys

from PIL import Image, ImageDraw

ROCK = [(40, 96), (78, 44), (150, 30), (206, 58), (236, 120), (224, 196),
        (170, 230), (82, 228), (28, 186), (20, 132)]
SIZES = [16, 20, 24, 32, 40, 48, 64, 128, 256]


def cubic(p0, p1, p2, p3, n=48):
    pts = []
    for i in range(n + 1):
        t = i / n
        a = (1 - t) ** 3
        b = 3 * (1 - t) ** 2 * t
        c = 3 * (1 - t) * t ** 2
        d = t ** 3
        pts.append((a * p0[0] + b * p1[0] + c * p2[0] + d * p3[0],
                    a * p0[1] + b * p1[1] + c * p2[1] + d * p3[1]))
    return pts


def band(y0, c1, c2, y3):
    # "M0 y0 C c1 c2 256 y3 V256 H0 Z"
    return cubic((0, y0), c1, c2, (256, y3)) + [(256, 256), (0, 256)]


def hexrgb(h):
    h = h.lstrip('#')
    return tuple(int(h[i:i + 2], 16) for i in (0, 2, 4)) + (255,)


def draw(size):
    k = size * 8 / 256  # scale from the 256 viewBox
    big = size * 8

    def sc(pts):
        return [(x * k, y * k) for x, y in pts]

    layers = Image.new('RGBA', (big, big), (0, 0, 0, 0))
    d = ImageDraw.Draw(layers)
    d.rectangle([0, 0, big, big], fill=hexrgb('#B4B2A9'))
    d.polygon(sc(band(88, (60, 74), (120, 100), 80)), fill=hexrgb('#888780'))
    d.polygon(sc(band(132, (70, 118), (150, 146), 126)), fill=hexrgb('#5F5E5A'))
    d.polygon(sc(band(178, (80, 168), (160, 192), 172)), fill=hexrgb('#444441'))

    # Clip the layers to the rock.
    mask = Image.new('L', (big, big), 0)
    ImageDraw.Draw(mask).polygon(sc(ROCK), fill=255)
    img = Image.new('RGBA', (big, big), (0, 0, 0, 0))
    img.paste(layers, (0, 0), mask)

    d = ImageDraw.Draw(img)
    # Outline, width 10 with round joins (a circle at each corner).
    w = 10 * k
    outline = sc(ROCK)
    d.line(outline + [outline[0]], fill=hexrgb('#2C2C2A'), width=round(w))
    for x, y in outline:
        d.ellipse([x - w / 2, y - w / 2, x + w / 2, y + w / 2], fill=hexrgb('#2C2C2A'))
    # Keyhole.
    gold = hexrgb('#FAC775')
    d.ellipse([(128 - 17) * k, (138 - 17) * k, (128 + 17) * k, (138 + 17) * k], fill=gold)
    d.polygon(sc([(119, 146), (137, 146), (141, 176), (115, 176)]), fill=gold)

    return img.resize((size, size), Image.LANCZOS)


def bmp_entry(im):
    """32-bit DIB for an .ico entry: header, BGRA rows bottom-up, AND mask."""
    w, h = im.size
    header = struct.pack('<IiiHHIIiiII', 40, w, h * 2, 1, 32, 0, 0, 0, 0, 0, 0)
    px = im.load()
    rows = bytearray()
    for y in range(h - 1, -1, -1):
        for x in range(w):
            r, g, b, a = px[x, y]
            rows += bytes((b, g, r, a))
    mask_row = ((w + 31) // 32) * 4
    mask = bytes(mask_row * h)  # all opaque in the mask; alpha decides
    return header + bytes(rows) + mask


def png_entry(im):
    buf = io.BytesIO()
    im.save(buf, 'PNG')
    return buf.getvalue()


def main():
    root = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
    out = os.path.join(root, 'src', 'estrato.ico')
    preview = sys.argv[1] if len(sys.argv) > 1 else None
    images = [draw(s) for s in SIZES]
    datas = [png_entry(im) if im.size[0] >= 256 else bmp_entry(im) for im in images]
    head = struct.pack('<HHH', 0, 1, len(images))
    offset = 6 + 16 * len(images)
    entries = b''
    for im, data in zip(images, datas):
        w = im.size[0]
        entries += struct.pack('<BBBBHHII', w % 256, w % 256, 0, 0, 1, 32, len(data), offset)
        offset += len(data)
    with open(out, 'wb') as f:
        f.write(head + entries + b''.join(datas))
    print('Wrote', out)
    if preview is None:
        return
    os.makedirs(preview, exist_ok=True)
    for s, im in zip(SIZES, images):
        im.save(os.path.join(preview, f'estrato-{s}.png'))
    # A sheet of every size, for a look.
    sheet = Image.new('RGBA', (sum(SIZES) + 10 * len(SIZES) + 10, 276), (255, 255, 255, 255))
    x = 10
    for im in images:
        sheet.paste(im, (x, 10), im)
        x += im.size[0] + 10
    sheet.save(os.path.join(preview, 'sheet.png'))


if __name__ == '__main__':
    main()
