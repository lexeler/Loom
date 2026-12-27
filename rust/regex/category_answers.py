def runs(text, singles):
    parts = []
    joined = False
    for character, answer in zip(text, singles, strict=True):
        if answer == ".":
            joined = False
            continue
        digits = character.encode().hex()
        if answer != f"={digits}.":
            return None
        parts.append(("" if joined else "=") + digits)
        joined = True
    return "".join(parts) + "."


def explained(text, singles, whole, unknown):
    different = {ord(c) for c, a, b in zip(text, *singles, strict=True) if a != b}
    if different <= unknown and all(runs(text, side) == result for side, result in zip(singles, whole, strict=True)):
        return different
    return set()
