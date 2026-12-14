#!/usr/bin/env python3
"""Build Workbench's App Store screenshots and creative assets.

Run capture.sh for each simulator to refresh the demo screens, then run
python3 scripts/listing-screenshots/compose.py. Uses Pillow, storefront_kit
and Apple Frames. Contact sheets go in build/listing for review.
"""
import os
import sys
from pathlib import Path

from PIL import Image, ImageDraw, ImageFont

sys.path.insert(0, os.path.expanduser("~/.claude/skills/app-store-assets/scripts"))
import storefront_kit as kit  # noqa: E402

ROOT = Path(__file__).resolve().parents[2]
RAW = ROOT / "fastlane/screenshots/raw"
OUT = ROOT / "fastlane/screenshots/en-US"
CREATIVE = ROOT / "fastlane/creative-assets"
CACHE = ROOT / "build/listing"
ART = ROOT / "website/assets/img"
DM_SANS = ROOT / "Bench/Resources/Fonts/DMSans.ttf"

# Brand and NightScene in BenchKit. Keep the same sequence as PhoneWelcome.
NIGHT = (5, 13, 41)
INK = (255, 255, 255)
SOFT = (225, 231, 252)
DUO_SIZE = (2007, 2853)

# Slug, demo screen, painting, phone headline and supporting copy.
STORY = [
    ("sessions", "list", "sunset", "Your agents,\nin your pocket",
     "Claude Code, Codex and Antigravity\nkeep working on your Mac."),
    ("allow", "permission", "forest", "Answer from\nanywhere",
     "Approve a command or send a reply."),
    ("follow", "working", "lake", "Follow along\nas they work",
     "Watch the checklist update live."),
    ("review", "changes", "sunset", "Review every\nchange",
     "Read diffs and check pull requests."),
    ("agents", "agent", "forest", "Give each agent\nits own branch",
     "Track a task from prompt to pull request."),
    ("widgets", "widgets", "lake", "Check in\nat a glance",
     "Add widgets to your Home Screen\nand Lock Screen."),
]


def scene(size, art, top):
    """Set the horizon just above the device and fade the foot into night."""
    w = size[0]
    img = kit.canvas(size, NIGHT)
    # The scenes are wide. Keep the trees at the sides and let the height
    # follow the position of the device, as the website does for its demo.
    horizon = {"sunset": .68, "lake": .49, "forest": .54}[art]
    height = round(top / horizon)
    width = max(w, round(height * 1.4))
    if art == "sunset":
        # Keep the crescent clear of a one-line headline on the wider devices.
        width = max(width, round(w * 1.18))
    painting = Image.open(ART / f"{art}.webp").convert("RGB").resize((width, height), Image.LANCZOS)
    mask = Image.new("L", (1, height))
    for y in range(height):
        alpha = min(1, (height - y) / (.16 * height))
        if art == "forest":
            alpha *= .55 + .45 * min(1, y / top)
        mask.putpixel((0, y), round(255 * alpha))
    img.paste(painting, ((w - width) // 2, 0), mask.resize(painting.size))
    return img


def type_block(img, copy, center, size, weight, max_width, color, tracking, leading):
    """Center a DM Sans block, keeping pair kerning with the app's tracking."""
    lines = copy.splitlines()
    while True:
        font = ImageFont.truetype(DM_SANS, size)
        font.set_variation_by_axes([40, weight])
        gap = size * tracking
        widths = [font.getlength(line) + gap * (len(line) - 1) for line in lines]
        if max(widths) <= max_width:
            break
        size -= 2
    draw = ImageDraw.Draw(img)
    x, y = center
    cap_height = -font.getbbox("H", anchor="ls")[1]
    y += (cap_height - (len(lines) - 1) * size * leading) / 2
    for line, width in zip(lines, widths):
        for i, char in enumerate(line):
            offset = font.getlength(line[:i + 1]) - font.getlength(char) + i * gap
            draw.text((x - width / 2 + offset, y), char, font=font, fill=color, anchor="ls")
        y += size * leading


def title(img, text, center, size, width):
    type_block(img, text, center, size, 650, width, INK, -.04, 1.0)


def subtitle(img, text, center, size, width):
    type_block(img, text, center, size, 450, width, SOFT, -.015, 1.16)


def duo_frame(path, bezel=44, screen_radius=120):
    """A simple bezel for the outer display, which Apple Frames lacks."""
    scr = Image.open(path).convert("RGBA")
    w, h = scr.size
    mask = Image.new("L", scr.size, 0)
    ImageDraw.Draw(mask).rounded_rectangle([0, 0, w - 1, h - 1], radius=screen_radius, fill=255)
    scr.putalpha(mask)
    W, H = w + 2 * bezel, h + 2 * bezel
    dev = Image.new("RGBA", (W, H), (0, 0, 0, 0))
    d = ImageDraw.Draw(dev)
    d.rounded_rectangle([0, 0, W - 1, H - 1], radius=screen_radius + bezel, fill=(196, 198, 204, 255))
    d.rounded_rectangle([7, 7, W - 8, H - 8], radius=screen_radius + bezel - 7, fill=(12, 12, 14, 255))
    dev.alpha_composite(scr, (bezel, bezel))
    return dev


def slide(prefix, spec):
    key, screen, art, heading, detail = spec
    if prefix == "iphone":
        # Keep the bottom actions visible on the permission and Changes screens.
        width = 1000 if key in ("allow", "review") else 1110
        top = 746
        img = scene(kit.IPHONE_69, art, top)
        title(img, heading, (660, 270), 158, 1160)
        subtitle(img, detail, (660, 522), 62, 1160)
        kit.device(img, RAW / f"iphone-{screen}.png", kit.IPHONE_17_PRO_MAX,
                   width=width, pos=((img.width - width) // 2, top), colour="Silver")
        return img

    ipad = prefix == "ipad"
    size, width, top = (kit.IPAD_13, 1600, 594) if ipad else (DUO_SIZE, 1490, 646)
    img = scene(size, art, top)
    cx = img.width // 2
    if ipad and key == "sessions":
        heading = "Your agents on iPad"
    title(img, heading.replace("\n", " "), (cx, 204), 168, img.width - 380)
    subtitle(img, detail.replace("\n", " "), (cx, 375), 78, img.width - 290)
    pos = (cx - width // 2, top)
    path = RAW / f"{prefix}-{screen}.png"
    if ipad:
        kit.device(img, path, kit.IPAD_PRO_13, width=width, pos=pos)
    else:
        dev = duo_frame(path)
        height = round(dev.height * width / dev.width)
        kit.place(img, dev.resize((width, height), Image.LANCZOS), pos, shadow_alpha=120)
    return img


def search():
    """The search image carries the same message as the first screenshot."""
    img = scene(kit.SEARCH_3x2, "lake", 1640)
    _, screen, _, heading, detail = STORY[0]
    title(img, heading, (1240, 640), 314, 2070)
    subtitle(img, detail, (1240, 1160), 116, 2090)
    kit.device(img, RAW / f"iphone-{screen}.png", kit.IPHONE_17_PRO_MAX,
               width=1280, pos=(2390, 220), colour="Silver")
    return img


def page_header():
    """The store supplies the title and app icon beside this landscape."""
    img = scene(kit.HEADER_21x9, "sunset", 1310)
    kit.device(img, RAW / "iphone-list.png", kit.IPHONE_17_PRO_MAX,
               width=1400, pos=((img.width - 1400) // 2, 180), colour="Silver")
    return img


def main():
    CACHE.mkdir(parents=True, exist_ok=True)
    # The 6.3-inch set is a local alternative to the 6.9-inch upload.
    for prefix, name, count, sheet in (
        ("iphone", "iphone69", 6, "contact-sheet.png"),
        ("ipad", "ipad13", 4, "contact-sheet-ipad.png"),
        ("duo", "duo", 5, "contact-sheet-duo.png"),
    ):
        paths = []
        for i, spec in enumerate(STORY[:count], 1):
            img = slide(prefix, spec)
            suffix = f"_{i:02}-{spec[0]}.png"
            path = OUT / (name + suffix)
            kit.save(img, str(path))
            paths.append(path)
            if prefix == "iphone":
                small = img.convert("RGB").resize((1206, 2622), Image.LANCZOS)
                kit.save(small, str(OUT / ("iphone63" + suffix)))
        kit.contact_sheet(paths, CACHE / sheet, thumb_height=900, columns=count)
    kit.save(search(), str(CREATIVE / "search-3x2.png"))
    kit.save(page_header(), str(CREATIVE / "header-21x9.png"))


if __name__ == "__main__":
    main()
