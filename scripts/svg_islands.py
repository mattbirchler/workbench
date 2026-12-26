"""Splits an SVG path into its islands: the shapes that don't touch each other,
each with its own holes. scripts/mingcute-symbols.py uses it to give an icon's
moving pieces (a clock's hands, a folder's plus) symbols of their own."""
import re

ARGS = {"m": 2, "l": 2, "h": 1, "v": 1, "c": 6, "s": 4, "q": 4, "t": 2, "a": 7, "z": 0}
NUMBER = re.compile(r"[\s,]*([-+]?(?:\d+\.?\d*|\.\d+)(?:e[-+]?\d+)?)")
FLAG = re.compile(r"[\s,]*([01])")


def commands(path):
    for match in re.finditer(r"([a-df-zA-DF-Z])([^a-df-zA-DF-Z]*)", path):
        letter, rest = match.groups()
        count, values, at = ARGS[letter.lower()], [], 0
        while True:
            is_flag = letter in "aA" and len(values) % 7 in (3, 4)
            found = (FLAG if is_flag else NUMBER).match(rest, at)
            if not found:
                break
            values.append(float(found.group(1)))
            at = found.end()
        if count == 0:
            yield letter, []
        for start in range(0, len(values), count or 1):
            # Pairs after a move are lines.
            repeat = {"m": "l", "M": "L"}.get(letter, letter) if start else letter
            yield repeat, values[start:start + count]


def contours(path):
    """Each contour as (absolute path data, its points)."""
    result, x, y, start = [], 0, 0, (0, 0)

    def begin():
        result.append(([f"M{x:.6g} {y:.6g}"], [(x, y)]))

    for letter, values in commands(path):
        kind, relative = letter.lower(), letter.islower()
        dx, dy = (x, y) if relative else (0, 0)
        if kind == "m":
            x, y = values[0] + dx, values[1] + dy
            start = (x, y)
            begin()
            continue
        if kind == "z":
            result[-1][0].append("Z")
            x, y = start
            continue
        if result[-1][0][-1] == "Z":
            begin()
        data, points = result[-1]
        if kind == "h":
            x = values[0] + dx
            data.append(f"H{x:.6g}")
        elif kind == "v":
            y = values[0] + dy
            data.append(f"V{y:.6g}")
        elif kind == "a":
            x, y = values[5] + dx, values[6] + dy
            data.append("A%g %g %g %d %d %.6g %.6g" % (*values[:5], x, y))
        else:
            values = [v + (dy if i % 2 else dx) for i, v in enumerate(values)]
            x, y = values[-2:]
            data.append(letter.upper() + " ".join(f"{v:.6g}" for v in values))
            if kind in "cs":
                points.append(tuple(values[-4:-2]))
        points.append((x, y))
    return [("".join(data), points) for data, points in result]


def contains(polygon, point):
    x, y = point
    inside = False
    for (ax, ay), (bx, by) in zip(polygon, polygon[1:] + polygon[:1]):
        if (ay > y) != (by > y) and x < (bx - ax) * (y - ay) / (by - ay) + ax:
            inside = not inside
    return inside


def islands(paths):
    """The path data of each island, in the order the icon draws them."""
    shapes = [contour for path in paths for contour in contours(path)]
    around = [[j for j, (_, outer) in enumerate(shapes)
               if j != i and sum(contains(outer, p) for p in points) > 0.6 * len(points)]
              for i, (_, points) in enumerate(shapes)]
    # Inside an even number of others is a shape, an odd number is a hole.
    groups = {i: [i] for i in range(len(shapes)) if len(around[i]) % 2 == 0}
    for i in range(len(shapes)):
        if len(around[i]) % 2:
            owner = max((j for j in around[i] if j in groups), key=lambda j: len(around[j]))
            groups[owner].append(i)
    return ["".join(shapes[i][0] for i in group) for group in groups.values()]
