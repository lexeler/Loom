import math
import re
import sys
from pathlib import Path

assets = Path(sys.argv[1])
names = Path(sys.argv[2])
boxes = Path(sys.argv[3])
out = Path(sys.argv[4])

WEIGHTS = ["light", "regular", "bold"]
STROKE = {"light": 12, "regular": 16, "bold": 24}
NUMBER = re.compile(r"[MmLlHhVvCcSsQqTtAaZz]|[-+]?(?:\d*\.\d+|\d+\.?)(?:[eE][-+]?\d+)?")
ARGS = {"M": 2, "L": 2, "H": 1, "V": 1, "C": 6, "S": 4, "Q": 4, "T": 2, "A": 7, "Z": 0}


def raw(weight, icon):
    folder = "fill" if weight == "fill" else weight
    suffix = "" if weight == "regular" else "-" + weight
    text = (assets / folder / (icon + suffix + ".svg")).read_text()
    body = re.sub(r"^<svg[^>]*>|</svg>\s*$", "", text.strip())
    if re.search(r"<(?!path\b|/)", body):
        raise SystemExit(f"{icon} {weight}: only path elements are taken")
    return " ".join(re.findall(r'\sd="([^"]+)"', body))


def absolute(d):
    tokens = NUMBER.findall(d)
    commands, at, start, index, command = [], (0.0, 0.0), (0.0, 0.0), 0, None
    while index < len(tokens):
        if tokens[index].isalpha():
            command = tokens[index]
            index += 1
            if command in "Zz":
                commands.append(("Z", []))
                at = start
                continue
        kind, relative = command.upper(), command.islower()
        values = [float(v) for v in tokens[index:index + ARGS[kind]]]
        index += ARGS[kind]
        if kind == "H":
            values = [values[0] + (at[0] if relative else 0)]
            at = (values[0], at[1])
        elif kind == "V":
            values = [values[0] + (at[1] if relative else 0)]
            at = (at[0], values[0])
        else:
            if relative and kind == "A":
                values[5] += at[0]
                values[6] += at[1]
            elif relative:
                for k in range(0, len(values), 2):
                    values[k] += at[0]
                    values[k + 1] += at[1]
            at = (values[-2], values[-1])
        if kind == "M":
            start = at
            command = "l" if relative else "L"
        commands.append((kind, values))
    return commands


def transform(d, sx, sy, tx, ty):
    pieces = []
    for kind, v in absolute(d):
        if kind == "Z":
            pieces.append("Z")
        elif kind == "H":
            pieces.append("H%.3f" % (v[0] * sx + tx))
        elif kind == "V":
            pieces.append("V%.3f" % (v[0] * sy + ty))
        elif kind == "A":
            sweep = int(v[4]) ^ (1 if sx * sy < 0 else 0)
            pieces.append("A%.3f,%.3f,%g,%d,%d,%.3f,%.3f" % (v[0] * abs(sx), v[1] * abs(sy), v[2], int(v[3]), sweep, v[5] * sx + tx, v[6] * sy + ty))
        else:
            pairs = ["%.3f,%.3f" % (v[k] * sx + tx, v[k + 1] * sy + ty) for k in range(0, len(v), 2)]
            pieces.append(kind + " ".join(pairs))
    return "".join(pieces)


def area(d):
    total, ring = 0.0, []
    for kind, v in absolute(d) + [("Z", [])]:
        if kind in ("M", "Z") and len(ring) > 2:
            total += sum(ring[k][0] * ring[(k + 1) % len(ring)][1] - ring[(k + 1) % len(ring)][0] * ring[k][1] for k in range(len(ring))) / 2
        if kind == "M":
            ring = []
        if kind == "H":
            ring.append((v[0], ring[-1][1]))
        elif kind == "V":
            ring.append((ring[-1][0], v[0]))
        elif kind != "Z":
            ring.append((v[-2], v[-1]))
    return total


def placed(d, scale, cx, cy, ink_centre):
    return transform(d, scale, scale, cx - ink_centre[0] * scale, cy - ink_centre[1] * scale)


def stadium(a, b, thickness):
    r = thickness / 2
    length = math.hypot(b[0] - a[0], b[1] - a[1])
    dx, dy = (b[0] - a[0]) / length, (b[1] - a[1]) / length
    nx, ny = dy, -dx
    p = [(a[0] + r * nx, a[1] + r * ny), (b[0] + r * nx, b[1] + r * ny), (b[0] - r * nx, b[1] - r * ny), (a[0] - r * nx, a[1] - r * ny)]
    return "M%.3f,%.3fL%.3f,%.3fA%.3f,%.3f,0,0,1,%.3f,%.3fL%.3f,%.3fA%.3f,%.3f,0,0,1,%.3f,%.3fZ" % (*p[0], *p[1], r, r, *p[2], *p[3], r, r, *p[0])


def rounded(x, y, w, h, r, clockwise):
    r = max(r, 0.5)
    if clockwise:
        return "M%.3f,%.3fH%.3fA%.3f,%.3f,0,0,1,%.3f,%.3fV%.3fA%.3f,%.3f,0,0,1,%.3f,%.3fH%.3fA%.3f,%.3f,0,0,1,%.3f,%.3fV%.3fA%.3f,%.3f,0,0,1,%.3f,%.3fZ" % (
            x + r, y, x + w - r, r, r, x + w, y + r, y + h - r, r, r, x + w - r, y + h, x + r, r, r, x, y + h - r, y + r, r, r, x + r, y)
    return "M%.3f,%.3fA%.3f,%.3f,0,0,0,%.3f,%.3fV%.3fA%.3f,%.3f,0,0,0,%.3f,%.3fH%.3fA%.3f,%.3f,0,0,0,%.3f,%.3fV%.3fA%.3f,%.3f,0,0,0,%.3f,%.3fZ" % (
        x + r, y, r, r, x, y + r, y + h - r, r, r, x + r, y + h, x + w - r, r, r, x + w, y + h - r, y + r, r, r, x + w - r, y)


def ink(d):
    xs, ys = [], []
    for kind, v in absolute(d):
        if kind == "H":
            xs.append(v[0])
        elif kind == "V":
            ys.append(v[0])
        elif kind != "Z":
            xs += v[0::2] if kind != "A" else [v[5]]
            ys += v[1::2] if kind != "A" else [v[6]]
    return (min(xs) + max(xs)) / 2, (min(ys) + max(ys)) / 2


def lock_inside_shield(shield, lock, scale, middle):
    return shield + placed(lock, scale, 128, middle, (128, 116))


def synthetic():
    icons = {}
    lock = raw("fill", "lock")
    cut_lock = lock
    shield_solid = raw("fill", "shield")
    if area(shield_solid) * area(lock.split("Z")[0] + "Z") > 0:
        cut_lock = transform(lock, -1, 1, 256, 0)
    icons["lock-shield"] = {w: lock_inside_shield(raw(w, "shield"), lock, 0.42, 122) for w in WEIGHTS}
    icons["lock-shield-solid"] = {w: lock_inside_shield(shield_solid, cut_lock, scale, 122) for w, scale in zip(WEIGHTS, (0.44, 0.5, 0.56))}

    octagon = raw("fill", "octagon")
    holes = {}
    for w in WEIGHTS:
        cross = raw(w, "x")
        if area(octagon) * area(cross) > 0:
            cross = transform(cross, -1, 1, 256, 0)
        holes[w] = octagon + placed(cross, 0.6, 128, 128, ink(cross))
    icons["x-octagon"] = holes

    diamonds = {}
    for weight in WEIGHTS:
        t = {"light": 12, "regular": 16, "bold": 22}[weight]
        arm = 28
        cross = stadium((128 - arm, 128 - arm), (128 + arm, 128 + arm), t) + stadium((128 - arm, 128 + arm), (128 + arm, 128 - arm), t)
        tick = stadium((92, 128), (116, 152), t) + stadium((116, 152), (164, 104), t)
        diamonds[weight] = (raw(weight, "diamond"), cross, tick)
    icons["x-diamond"] = {w: diamonds[w][0] + diamonds[w][1] for w in WEIGHTS}
    icons["check-diamond"] = {w: diamonds[w][0] + diamonds[w][2] for w in WEIGHTS}

    bars = {}
    for weight in WEIGHTS:
        t = STROKE[weight]
        x, y, w, h = 24, 40, 208, 176
        gap = 8
        inner_left, inner_right, inner_bottom = x + t + gap, x + w - t - gap, y + h - t - gap
        top = y + h - h / 3
        bars[weight] = rounded(x, y, w, h, 16, True) + rounded(x + t, y + t, w - 2 * t, h - 2 * t, 16 - t, False) + rounded(inner_left, top, inner_right - inner_left, inner_bottom - top, 4, True)
    icons["rectangle-third"] = bars
    return icons


SYNTH = synthetic()


def path_of(weight, icon):
    if icon in SYNTH:
        return SYNTH[icon].get("solid" if weight == "fill" else weight, "")
    return raw(weight, icon)


rows = [line.rstrip("\n").split("\t") for line in names.read_text().splitlines() if line.strip()]
used = {}
for sf, icon, variant, *_ in rows:
    entry = used.setdefault(icon, {"outline": False, "solid": False})
    entry["solid" if variant == "fill" else "outline"] = True

icons = sorted(used)
index = {icon: n for n, icon in enumerate(icons)}
lines = ["use super::Icon;", "", "pub const ICONS: &[Icon] = &["]
for icon in icons:
    entry = used[icon]
    paths = [path_of(w, icon) if entry["outline"] else "" for w in WEIGHTS]
    solid = path_of("fill", icon) if entry["solid"] else ""
    lines.append("    Icon { light: \"%s\", regular: \"%s\", bold: \"%s\", solid: \"%s\" }," % (paths[0], paths[1], paths[2], solid))
lines += ["];", "", "pub const NAMES: &[(&str, u16, bool)] = &["]
for sf, icon, variant, *_ in sorted(rows):
    lines.append('    ("%s", %d, %s),' % (sf, index[icon], "true" if variant == "fill" else "false"))
lines += ["];", "", "pub const BOXES: &[(&str, [u16; 8])] = &["]
for line in sorted(boxes.read_text().splitlines()):
    name, *values = line.split("\t")
    lines.append('    ("%s", [%s]),' % (name, ", ".join(values)))
lines.append("];")
out.write_text("\n".join(lines) + "\n")
print(len(icons), "icons", len(rows), "names")
