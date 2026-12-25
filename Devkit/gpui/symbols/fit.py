import sys
from collections import defaultdict
from pathlib import Path

WEIGHTS = ["light", "regular", "semibold", "bold"]
SIZES = [12.0, 15.0, 19.0, 24.0]

measured = defaultdict(dict)
for line in Path(sys.argv[1]).read_text().splitlines()[1:]:
    name, size, weight, width, height = line.split("\t")
    if width != "none":
        measured[name][(float(size), weight)] = (float(width), float(height))

worst, rows = 0.0, []
for name in sorted(measured):
    values = []
    for weight in WEIGHTS:
        for axis in (0, 1):
            best = min(
                ((max(abs(k / 1000 * size - measured[name][(size, weight)][axis]) for size in SIZES), k) for k in range(0, 3000)),
            )
            worst = max(worst, best[0])
            values.append(best[1])
    rows.append("\t".join([name] + [str(v) for v in values]))
Path(sys.argv[2]).write_text("\n".join(rows) + "\n")
print(len(rows), "names", "largest difference at 12 to 24 pt: %.2f" % worst)
