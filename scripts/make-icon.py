"""Draw the app's code-native wave mark; no downloaded images or fonts."""
import math
import pathlib
import struct
import zlib

root = pathlib.Path(__file__).resolve().parent.parent / "dist" / "AppIcon.iconset"
root.mkdir(parents=True, exist_ok=True)


def png(size):
    rows = []
    for y in range(size):
        row = bytearray([0])
        for x in range(size):
            px, py = (x + .5) / size, (y + .5) / size
            dx, dy = max(abs(px - .5) - .285, 0), max(abs(py - .5) - .285, 0)
            distance = math.hypot(dx, dy)
            alpha = min(1, max(0, (.18 - distance) * size + .5))
            t = (px + py) / 2
            color = [int(47 - t * 24), int(107 - t * 36), int(77 - t * 25)]
            for offset in [-.13, 0, .13]:
                wave = .5 + offset + .052 * math.sin((px - .22) * 2 * math.pi / .56)
                stroke = min(1, max(0, (.014 - abs(py - wave)) * size + .5)) if .24 < px < .76 else 0
                if stroke:
                    color = [int(a * (1 - stroke) + b * stroke) for a, b in zip(color, [236, 246, 218])]
            row.extend(color + [int(alpha * 255)])
        rows.append(row)

    def chunk(kind, data):
        return struct.pack('!I', len(data)) + kind + data + struct.pack('!I', zlib.crc32(kind + data) & 0xffffffff)
    return b'\x89PNG\r\n\x1a\n' + chunk(b'IHDR', struct.pack('!IIBBBBB', size, size, 8, 6, 0, 0, 0)) + chunk(b'IDAT', zlib.compress(b''.join(rows), 8)) + chunk(b'IEND', b'')


for base in [16, 32, 128, 256, 512]:
    for scale in [1, 2]:
        suffix = '@2x' if scale == 2 else ''
        (root / f'icon_{base}x{base}{suffix}.png').write_bytes(png(base * scale))

# ICNS supports PNG elements directly. Write the container without depending on
# iconutil's GUI image services, which are unavailable in some build sandboxes.
elements = []
for kind, filename in [
    (b'icp4', 'icon_16x16.png'), (b'icp5', 'icon_32x32.png'),
    (b'icp6', 'icon_32x32@2x.png'), (b'ic07', 'icon_128x128.png'),
    (b'ic08', 'icon_256x256.png'), (b'ic09', 'icon_512x512.png'),
    (b'ic10', 'icon_512x512@2x.png'),
]:
    data = (root / filename).read_bytes()
    elements.append(kind + struct.pack('!I', len(data) + 8) + data)
body = b''.join(elements)
(root.parent / 'AppIcon.icns').write_bytes(b'icns' + struct.pack('!I', len(body) + 8) + body)
