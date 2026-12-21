"""Validate the Debug frame export and reproduce per-scene statistics."""
import csv
import math
from pathlib import Path
from statistics import median
import sys


def report(path):
    print(path)
    with path.open(newline="") as stream:
        rows = list(csv.DictReader(stream))
    scenes = [(310, "glass"), (8703, "glass"), (331312, "glass"),
              (331312, "flat"), (331312, "sky")]
    if len(rows) != len(scenes) * 120:
        raise ValueError("Expected five scenes with 120 samples each")
    print("sources panel  views draws   CPU p50 / p95   GPU p95   wait p95   step p50 / p95 (ms)")
    for i, (count, panel) in enumerate(scenes):
        frames = rows[i * 120:(i + 1) * 120]
        for j, r in enumerate(frames, 1):
            if (int(r["sources"]), r["panel"], int(r["sample"])) != (count, panel, j):
                raise ValueError(f"Unexpected scene or sample at row {120*i+j}")
            if int(r["views"]) != 1:
                raise ValueError(f"Unexpected explorer view count in {panel} sample {j}")

        def timings(key):
            values = sorted(float(r[key]) for r in frames if r[key])
            if any(not math.isfinite(v) or v < 0 for v in values):
                raise ValueError(f"Invalid timing for {key}")
            if key != "gpu_ms" and len(values) != 120:
                raise ValueError(f"Missing timing for {key}")
            return values

        cpu, gpu = timings("cpu_ms"), timings("gpu_ms")
        wait, step = timings("drawable_wait_ms"), timings("step_ms")
        gpu95 = f"{gpu[113]:.3f}" if len(gpu) == 120 else "n/a"
        draws = sorted(int(r["draws"]) for r in frames)
        if panel == "sky" and set(draws) != {1}:
            raise ValueError("Expected one sky draw in every baseline frame")
        print(f"{count:7} {panel:5}      1 {median(draws):5g}   {median(cpu):.3f} / {cpu[113]:.3f}"
              f"    {gpu95:>6}     {wait[113]:6.3f}   {median(step):6.3f} / {step[113]:.3f}")


if __name__ == "__main__":
    for file in list(map(Path, sys.argv[1:])) or sorted(Path(__file__).with_name("Results").glob("frames-*.csv")):
        report(file)
