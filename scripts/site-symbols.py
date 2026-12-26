#!/usr/bin/env python3
"""Builds BenchKit's Sites.xcassets: one custom SF Symbol per site logo named
in BenchKit/Sources/BenchKit/UI/LinkSite.swift. Run it after changing that
table. Needs npm and SwiftDraw (brew install swiftdraw). The output is
committed, so building the app needs neither.

The logos come from Simple Icons (CC0, simpleicons.org) by way of the
@iconify-json/simple-icons package, pinned below."""
import json, os, re, shutil, subprocess, sys, tempfile

PACKAGE = "@iconify-json/simple-icons@1.2.107"

root = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
table = os.path.join(root, "BenchKit", "Sources", "BenchKit", "UI", "LinkSite.swift")
catalog = os.path.join(root, "BenchKit", "Sources", "BenchKit", "Resources", "Sites.xcassets")

if not shutil.which("swiftdraw"):
    sys.exit("swiftdraw not found: brew install swiftdraw")

with open(table) as f:
    names = sorted(set(re.findall(r'^\s*"[^"]+": "([a-z0-9-]+)",', f.read(), re.M)))
if not names:
    sys.exit(f"no logo names found in {table}")

work = tempfile.mkdtemp()
subprocess.run(["npm", "pack", PACKAGE, "--silent"], cwd=work, check=True, stdout=subprocess.DEVNULL)
tarball = next(n for n in os.listdir(work) if n.endswith(".tgz"))
subprocess.run(["tar", "xzf", tarball], cwd=work, check=True)
with open(os.path.join(work, "package", "icons.json")) as f:
    data = json.load(f)
icons, size = data["icons"], data.get("width", 24)

missing = [n for n in names if n not in icons]
if missing:
    sys.exit("not in Simple Icons: " + ", ".join(missing))

shutil.rmtree(catalog, ignore_errors=True)
os.makedirs(catalog)
with open(os.path.join(catalog, "Contents.json"), "w") as f:
    json.dump({"info": {"author": "xcode", "version": 1}}, f, indent=2)

for name in names:
    body = icons[name]["body"].replace("currentColor", "#000")
    svg = os.path.join(work, f"{name}.svg")
    with open(svg, "w") as f:
        f.write(f'<svg xmlns="http://www.w3.org/2000/svg" width="{size}" height="{size}" viewBox="0 0 {size} {size}">{body}</svg>')
    asset = f"site.{name}"
    folder = os.path.join(catalog, f"{asset}.symbolset")
    os.makedirs(folder)
    # Logos fill their grid, so the grid is the symbol: all one size.
    subprocess.run(["swiftdraw", svg, "--format", "sfsymbol", "--insets", "0,0,0,0", "--quiet",
                    "--output", os.path.join(folder, f"{asset}.svg")], check=True)
    with open(os.path.join(folder, "Contents.json"), "w") as f:
        json.dump({"info": {"author": "xcode", "version": 1},
                   "symbols": [{"filename": f"{asset}.svg", "idiom": "universal"}]}, f, indent=2)

shutil.rmtree(work)
print(f"wrote {len(names)} symbols to {os.path.relpath(catalog, root)}")
