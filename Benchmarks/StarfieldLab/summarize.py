"""Validate a Starfield Lab flight and compute submission cadence from its CSV."""

import csv
import math
import sys
from collections import defaultdict
from pathlib import Path
from statistics import median


def summarize(path):
    with path.open(newline="") as stream:
        rows = list(csv.DictReader(stream))
    geometry = {(r["width"], r["height"], r["scale"]) for r in rows}
    if len(geometry) != 1:
        raise ValueError("Empty file or changing viewport")
    modes = ["Canvas", "Grouped Canvas"]
    if any(r["mode"] == "Metal" for r in rows):
        modes.append("Metal")
    order = modes + modes[::-1]
    samples = defaultdict(list)
    costs = defaultdict(list)
    for row in rows:
        number = int(row["pass"])
        mode = row["mode"]
        elapsed, cost = float(row["elapsed_s"]), float(row["callback_ms"])
        if (number not in range(1, len(order) + 1) or mode != order[number - 1]
                or int(row["sources"]) != 300_000 or float(row["duration_s"]) != 6
                or not 0 <= elapsed < 6 or not 0 <= cost < math.inf):
            raise ValueError(f"Invalid record in pass {number}")
        times = samples[number]
        if times and times[-1] >= elapsed:
            raise ValueError(f"Out-of-order timestamp in pass {number}")
        times.append(elapsed)
        costs[mode].append(cost)

    print(path, *geometry)
    rates = {}
    for mode in modes:
        gaps = []
        counts = []
        for i, current in enumerate(order, 1):
            if current != mode:
                continue
            times = samples[i]
            if len(times) < 2:
                raise ValueError(f"Missing or incomplete pass {i}")
            counts.append(len(times))
            # Never include the warmup or the gap between two passes.
            gaps.extend((b - a) * 1000 for a, b in zip(times, times[1:]))
        p95 = sorted(gaps)[math.ceil(len(gaps) * .95) - 1]
        rates[mode] = sum(counts) / 12
        print(f"{mode:15} {counts!s:12} {rates[mode]:5.2f} updates/s  "
              f"p95 gap {p95:6.2f} ms  median callback {median(costs[mode]):.3f} ms")
    if "Metal" in rates:
        print(f"Metal / fastest Canvas {rates['Metal'] / max(rates[m] for m in modes[:2]):.2f}×")
        print(f"Metal / individual Canvas {rates['Metal'] / rates['Canvas']:.2f}×")


if __name__ == "__main__":
    if len(sys.argv) < 2:
        sys.exit("Usage: python3 summarize.py Results/*.csv")
    for filename in sys.argv[1:]:
        summarize(Path(filename))
