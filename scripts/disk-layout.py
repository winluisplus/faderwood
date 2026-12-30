#!/usr/bin/env python3
"""Writes the .DS_Store that tells Finder how the disk image's window looks: its size, picture and icon places.
Written directly rather than by scripting Finder, which would open windows and ask for permission.
Usage: disk-layout.py <mounted disk> <volume name>"""
import os, plistlib, struct, sys

root, volume = sys.argv[1], sys.argv[2]
MAC = 2082844800                                    # seconds from 1904, where Mac dates begin, to 1970
picture = ".background/background.tiff"

def alias():
    """An alias record, version 2, which is how Finder remembers the picture."""
    disk, folder, file = (os.stat(os.path.join(root, p)) for p in ("", ".background", picture))
    made, born = int(disk.st_birthtime) + MAC, int(file.st_birthtime) + MAC
    name = os.path.basename(picture)
    pascal = lambda s, n: struct.pack("%dp" % n, s.encode("mac_roman"))
    wide = lambda s: struct.pack(">H", len(s)) + s.encode("utf-16-be")
    body = struct.pack(">h28sI2shI64sII4s4shhI2s10s", 0, pascal(volume, 28), made, b"H+", 5, folder.st_ino, pascal(name, 64), file.st_ino, born, b"\0" * 4, b"\0" * 4, -1, -1, 0, b"\0\0", b"\0" * 10)
    tags = [(0, b".background"), (1, struct.pack(">I", folder.st_ino)), (2, (volume + ":.background:" + name).encode("mac_roman")), (14, wide(name)), (15, wide(volume)),
            (16, struct.pack(">Q", made << 16)), (17, struct.pack(">Q", born << 16)), (18, ("/" + picture).encode()), (19, ("/Volumes/" + volume).encode())]
    for tag, data in tags: body += struct.pack(">hH", tag, len(data)) + data + b"\0" * (len(data) % 2)
    body += struct.pack(">hH", -1, 0)
    return b"\0" * 4 + struct.pack(">HH", len(body) + 8, 2) + body

def record(name, key, kind, data): return (name.lower(), key), struct.pack(">I", len(name)) + name.encode("utf-16-be") + key + kind + data
def blob(name, key, data): return record(name, key, b"blob", struct.pack(">I", len(data)) + data)
def place(name, x, y): return blob(name, b"Iloc", struct.pack(">IIII", x, y, 0xFFFFFFFF, 0xFFFF0000))

window = dict(WindowBounds="{{240, 180}, {760, 508}}", ShowSidebar=False, ShowToolbar=False, ShowStatusBar=False, ShowPathbar=False, ShowTabView=False, ContainerShowSidebar=False, PreviewPaneVisibility=False, SidebarWidth=0)
icons = dict(viewOptionsVersion=1, backgroundType=2, backgroundImageAlias=alias(), backgroundColorRed=1.0, backgroundColorGreen=1.0, backgroundColorBlue=1.0, gridOffsetX=0.0, gridOffsetY=0.0, gridSpacing=100.0,
             arrangeBy="none", showIconPreview=True, showItemInfo=False, labelOnBottom=True, textSize=15.0, iconSize=160.0, scrollPositionX=0.0, scrollPositionY=0.0)
binary = lambda d: plistlib.dumps(d, fmt=plistlib.FMT_BINARY)
records = sorted([blob(".", b"bwsp", binary(window)), blob(".", b"icvp", binary(icons)), record(".", b"icvl", b"type", b"icnv"), record(".", b"vSrn", b"long", struct.pack(">I", 1)),
                  place("Faderwood.app", 190, 185), place("Applications", 570, 185)])

# One page of records inside the file's own block allocator, whose blocks are powers of two.
leaf = struct.pack(">II", 0, len(records)) + b"".join(r for _, r in records); assert len(leaf) <= 4096
tree = struct.pack(">IIIII", 2, 0, len(records), 1, 4096)
blocks = [2048 | 11, 32 | 5, 4096 | 12]
free = [[1 << w] if 6 <= w <= 10 or 13 <= w <= 30 else [] for w in range(32)]
info = struct.pack(">II", len(blocks), 0) + b"".join(struct.pack(">I", b) for b in blocks + [0] * (256 - len(blocks)))
info += struct.pack(">I", 1) + b"\x04DSDB" + struct.pack(">I", 1) + b"".join(struct.pack(">I", len(f)) + b"".join(struct.pack(">I", o) for o in f) for f in free)
space = bytearray(8192)
space[0:16] = b"Bud1" + struct.pack(">III", 2048, 2048, 2048)
for at, data in ((32, tree), (2048, info), (4096, leaf)): space[at:at + len(data)] = data
with open(os.path.join(root, ".DS_Store"), "wb") as f: f.write(struct.pack(">I", 1) + bytes(space))
