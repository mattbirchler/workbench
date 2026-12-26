#!/usr/bin/env python3
"""Builds BenchKit's MingCute.xcassets: one custom SF Symbol per MingCute icon
named in BenchKit/Sources/BenchKit/UI/BenchSymbol.swift. Run it after changing
that table. Needs npm and SwiftDraw (brew install swiftdraw). The output is
committed, so building the app needs neither.

The icons come from the @iconify-json/mingcute package, pinned below, which
carries MingCute's SVGs unchanged (Apache 2.0, see licenses/MingCute-LICENSE.txt)."""
import json, os, re, shutil, subprocess, sys, tempfile

from svg_islands import islands

PACKAGE = "@iconify-json/mingcute@1.2.10"
# MingCute draws on a 24-point grid with room around each icon. Trimming 3
# points top and bottom lines the icons up with the text's cap height about
# as SF Symbols do; the sides are trimmed to each icon's own width.
VERTICAL_INSET = 3

# Icons whose pieces move on their own (see IconMotion.swift). Each also gets a
# symbol named "mingcute.<icon>.pieces", the same drawing with every piece on a
# layer of its own. One symbol rather than one per piece, because the system
# rounds each symbol's bounds separately and pieces would sit half a point
# apart. The order here is the layer order IconMotion.swift counts in, and
# three is the most a symbol can color one by one. A piece is a list of the
# icon's islands, or path data where the artwork joins what should move.
PARTS = {
    "add-square-line": {"plus": [0], "frame": [1]},
    "arrow-down-circle-line": {"arrow": [0], "ring": [1]},
    "arrow-up-circle-line": {"arrow": [0], "ring": [1]},
    "braces-line": {"right": [0], "left": [1]},
    "chat-1-line": {"lines": [0, 1], "bubble": [2]},
    "chat-2-line": {"eyes": [0, 1], "bubble": [2]},
    "clipboard-line": {"lines": [0, 1], "board": [2]},
    "code-line": {"slash": [0], "right": [1], "left": [2]},
    "compass-line": {"needle": [0, 1], "ring": [2]},
    "copy-2-line": {"front": [0], "back": [1]},
    # The lid is joined to the can along y = 7. The can starts a hair above
    # the cut, so no line shows between them at rest.
    "delete-2-line": {
        "lid": "M19.936 7L4.064 7c-.209-.016-.376-.025-.564-.134c-.655-.378-.655-1.354 0-1.732c.175-.101.302-.121.5-.134h3.279"
               "l.561-1.683A2.025 2.025 0 0 1 9.668 2h4.664a2.03 2.03 0 0 1 1.828 1.317L16.721 5H20c.198.013.325.033.5.134"
               "c.655.378.655 1.354 0 1.732c-.188.109-.355.118-.564.134ZM9.725 4.005L9.387 5h5.226l-.338-.995Z",
        "can": "M13.034 10.741c.226-.842 1.396-.996 1.832-.241c.101.175.121.302.134.5v5c-.03.451-.288.844-.741.966"
               "c-.656.176-1.217-.327-1.259-.966v-5ZM9.034 10.741c.226-.842 1.396-.996 1.832-.241c.101.175.121.302.134.5v5"
               "c-.03.451-.288.844-.741.966c-.656.176-1.217-.327-1.259-.966v-5Z"
               "M19.936 6.96L19.936 7l-.816 12.238c-.079.749-.384 1.435-.94 1.955s-1.259.778-2.013.807H7.833"
               "c-1.058-.041-2.027-.57-2.563-1.499a3.1 3.1 0 0 1-.39-1.263L4.064 7V6.96H6.069V7l.802 12.028"
               "c.013.13.025.218.072.337c.161.41.543.619.967.635h8.18c.322-.012.615-.121.82-.38c.139-.175.196-.373.219-.592"
               "L17.931 7V6.96Z",
    },
    "edit-line": {"page": [0], "pencil": [1]},
    "external-link-line": {"box": [0], "arrow": [1]},
    "file-new-line": {"plus": [0], "page": [1]},
    "file-search-line": {"lens": [0], "page": [1]},
    "git-compare-line": {"left": [0], "right": [1]},
    "git-pull-request-line": {"left": [0], "right": [1]},
    "group-line": {"front": [0, 3], "back": [1, 2]},
    "history-line": {"ring": [0], "hands": [1]},
    "link-line": {"lower": [0], "upper": [1]},
    "list-check-line": {"bottom": [0, 1], "middle": [2, 3], "top": [4, 5]},
    "magic-2-line": {"wand": [0], "sparks": [1, 2, 3, 4, 5, 6, 7]},
    "message-3-line": {"eyes": [0, 1], "bubble": [2]},
    "mic-line": {"stand": [0], "capsule": [1]},
    "moon-sleep-line": {"moon": [0], "z": [1]},
    "more-2-line": {"bottom": [0], "middle": [1], "top": [2]},
    "new-folder-line": {"plus": [0], "folder": [1]},
    "question-line": {"mark": [0, 1], "ring": [2]},
    "sparkles-2-line": {"big": [0], "small": [1, 2]},
    "sparkles-line": {"small": [0], "big": [1]},
    "target-line": {"arrow": [0], "rings": [1, 2]},
    "terminal-box-line": {"cursor": [0], "prompt": [1], "frame": [2]},
    "time-line": {"hands": [0], "ring": [1]},
    "user-3-line": {"body": [0], "head": [1]},
    "volume-line": {"speaker": [0], "far": [1], "near": [2]},
}

root = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
table = os.path.join(root, "BenchKit", "Sources", "BenchKit", "UI", "BenchSymbol.swift")
catalog = os.path.join(root, "BenchKit", "Sources", "BenchKit", "Resources", "MingCute.xcassets")

if not shutil.which("swiftdraw"):
    sys.exit("swiftdraw not found: brew install swiftdraw")

with open(table) as f:
    names = sorted(set(re.findall(r'^\s*"[^"]+": "([a-z0-9-]+)",', f.read(), re.M)))
if not names:
    sys.exit(f"no icon names found in {table}")

work = tempfile.mkdtemp()
subprocess.run(["npm", "pack", PACKAGE, "--silent"], cwd=work, check=True, stdout=subprocess.DEVNULL)
tarball = next(n for n in os.listdir(work) if n.endswith(".tgz"))
subprocess.run(["tar", "xzf", tarball], cwd=work, check=True)
with open(os.path.join(work, "package", "icons.json")) as f:
    data = json.load(f)
icons, size = data["icons"], data.get("width", 24)

missing = [n for n in [*names, *PARTS] if n not in icons]
if missing:
    sys.exit("not in MingCute: " + ", ".join(missing))

shutil.rmtree(catalog, ignore_errors=True)
os.makedirs(catalog)
with open(os.path.join(catalog, "Contents.json"), "w") as f:
    json.dump({"info": {"author": "xcode", "version": 1}}, f, indent=2)

def write_svg(name, body):
    svg = os.path.join(work, f"{name}.svg")
    with open(svg, "w") as f:
        f.write(f'<svg xmlns="http://www.w3.org/2000/svg" width="{size}" height="{size}" viewBox="0 0 {size} {size}">{body}</svg>')
    return svg


def write_symbol(name, svg, insets):
    asset = f"mingcute.{name}"
    folder = os.path.join(catalog, f"{asset}.symbolset")
    os.makedirs(folder)
    subprocess.run(["swiftdraw", svg, "--format", "sfsymbol", "--insets", insets, "--quiet",
                    "--output", os.path.join(folder, f"{asset}.svg")], check=True)
    with open(os.path.join(folder, "Contents.json"), "w") as f:
        json.dump({"info": {"author": "xcode", "version": 1},
                   "symbols": [{"filename": f"{asset}.svg", "idiom": "universal"}]}, f, indent=2)


LAYERS = ["primary", "secondary", "tertiary"]


def write_layers(name, insets):
    """The icon's symbol again, with its pieces on separate layers."""
    drawing = r'(<g id="{}"[^>]*>)(.*?)(</g>)'
    asset = f"mingcute.{name}"
    write_symbol(f"{name}.pieces", os.path.join(work, f"{name}.svg"), insets)
    target = os.path.join(catalog, f"{asset}.pieces.symbolset", f"{asset}.pieces.svg")
    with open(target) as f:
        symbol = f.read()
    layers = []
    for part, path in pieces(name):
        out = os.path.join(work, f"{name}.{part}.symbol.svg")
        subprocess.run(["swiftdraw", write_svg(f"{name}.{part}", f'<path fill="#000" d="{path}"/>'), "--format", "sfsymbol",
                        "--insets", insets, "--quiet", "--output", out], check=True)
        with open(out) as f:
            layers.append(f.read())
    for weight in ("Ultralight-S", "Regular-S", "Black-S"):
        pattern = re.compile(drawing.format(weight), re.S)
        paths = "".join(
            f'\n            <path class="monochrome-{i} multicolor-{i}:tintColor hierarchical-{i}:{LAYERS[i]}" d="{d}" />'
            for i, layer in enumerate(layers)
            for d in re.findall(r' d="([^"]+)"', pattern.search(layer).group(2)))
        symbol = pattern.sub(lambda m: m.group(1) + paths + "\n        " + m.group(3), symbol)
    with open(target, "w") as f:
        f.write(symbol)


def pieces(name):
    """Each moving piece of an icon, as (its name, its path data)."""
    parts = PARTS.get(name, {})
    whole = islands(re.findall(r'<path[^>]*? d="([^"]+)"', icons[name]["body"]))
    listed = [i for part in parts.values() if isinstance(part, list) for i in part]
    if listed and sorted(listed) != list(range(len(whole))):
        sys.exit(f"{name} has {len(whole)} islands, and its parts name {sorted(listed)}")
    for part, content in parts.items():
        yield part, content if isinstance(content, str) else "".join(whole[i] for i in content)


for name in names:
    svg = write_svg(name, icons[name]["body"].replace("currentColor", "#000"))

    # Ask SwiftDraw for the icon's own bounds, then keep its sides and use
    # the fixed grid inset for top and bottom.
    probe = subprocess.run(["swiftdraw", svg, "--format", "sfsymbol", "--insets", "auto", "--output", svg + ".probe"],
                           capture_output=True, text=True, check=True)
    probe = probe.stdout + probe.stderr
    auto = re.search(r"--insets (-?[\d.]+),(-?[\d.]+),(-?[\d.]+),(-?[\d.]+)", probe)
    left, right = auto.group(2), auto.group(4)
    insets = f"{VERTICAL_INSET},{left},{VERTICAL_INSET},{right}"

    write_symbol(name, svg, insets)
    if name in PARTS:
        write_layers(name, insets)

shutil.rmtree(work)
print(f"wrote {len(names)} symbols, {len(PARTS)} of them again in pieces, to {os.path.relpath(catalog, root)}")
