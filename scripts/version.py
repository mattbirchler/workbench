#!/usr/bin/env python3
"""Reads or sets an app's version and build number in project.yml.

  version.py get              prints the Mac app's "<version> <build>"
  version.py set 0.3 7        sets them
  version.py --phone get      the same for the iPhone app and its extensions
  version.py --phone set 0.1.0 4
  version.py --next get       the same for the new iPhone app and its widgets
  version.py --next set 2.0 3
"""
import re
import sys

args = sys.argv[1:]
which = "mac"
if args[:1] == ["--phone"]:
    which, args = "phone", args[1:]
elif args[:1] == ["--next"]:
    which, args = "next", args[1:]

PATH = "project.yml"
text = open(PATH).read()

# Each app's targets, which share a version. A target's block runs from
# its name to the next target's (or the end of the file).
TARGETS = {
    "phone": ["BenchPhone", "BenchPhoneNotifications", "BenchPhoneWidgets"],
    "next": ["BenchNext", "BenchNextWidgets"],
}


def span(name):
    start = text.index(f"\n  {name}:\n")
    following = re.search(r"\n  [A-Za-z][\w-]*:\n", text[start + 1:])
    return start, start + 1 + following.start() if following else len(text)


if which == "mac":
    # The Mac app's block runs from "  Bench:" to the iPhone app, taking
    # in its widgets, tests and helper.
    spans = [(text.index("\n  Bench:\n"), text.index("\n  BenchPhone:\n"))]
else:
    spans = [span(name) for name in TARGETS[which]]


def field(name):
    start, end = spans[0]
    return re.search(rf"{name}: (\S+)", text[start:end]).group(1).strip('"')


if args[0] == "get":
    print(field("MARKETING_VERSION"), field("CURRENT_PROJECT_VERSION"))
elif args[0] == "set":
    version, build = args[1], args[2]
    # Last block first, so the earlier ones' positions still hold.
    for start, end in sorted(spans, reverse=True):
        block = text[start:end]
        # Quoted, or YAML reads a version like 0.10 as the number 0.1, and
        # the app ships saying it's 0.1.
        block = re.sub(r"MARKETING_VERSION: \S+", f'MARKETING_VERSION: "{version}"', block)
        block = re.sub(r"CURRENT_PROJECT_VERSION: \S+", f"CURRENT_PROJECT_VERSION: {build}", block)
        text = text[:start] + block + text[end:]
    open(PATH, "w").write(text)
