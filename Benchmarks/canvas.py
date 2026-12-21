"""Validate SwiftUI exports and report per-frame costs, in milliseconds."""
import csv
import math
import statistics
import sys
from pathlib import Path


def summarize(path):
    with path.open() as file:
        rows = list(csv.DictReader(file))
    assert len(rows) == 120
    print(path.name)
    print("sources mode visible median | projection | callback | combined p50 / p95 | export total p50")
    for count in (300000, 331312):
        reference = None
        for mode in ("individual", "batched"):
            group = [r for r in rows if int(r["sources"]) == count and r["mode"] == mode]
            assert [int(r["sample"]) for r in group] == list(range(30))
            visible = [int(r["visible"]) for r in group]
            assert all(0 < n <= count for n in visible)
            assert reference is None or visible == reference
            reference = visible
            projection = [float(r["projection_ms"]) for r in group]
            callback = [float(r["callback_ms"]) for r in group]
            total = [float(r["total_ms"]) for r in group]
            combined = [p + c for p, c in zip(projection, callback)]
            assert all(math.isfinite(t) and 0 < p and 0 < c and p + c <= t
                       for p, c, t in zip(projection, callback, total))
            p95 = sorted(combined)[math.ceil(len(group) * 0.95) - 1]
            median = statistics.median
            print(f"{count} {mode:10} {median(visible):7.1f} | {median(projection):.3f} | "
                  f"{median(callback):.3f} | {median(combined):.3f} / {p95:.3f} | {median(total):.3f}")


if __name__ == "__main__":
    results = Path(__file__).parent / "Results"
    for file in sys.argv[1:] or [results / "canvas-m4-pro.csv", results / "canvas-m4-pro-repeat.csv"]:
        summarize(Path(file))
