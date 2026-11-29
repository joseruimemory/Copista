"""Measure the Core ML conversions of UVDoc against PyTorch on real page crops.

    python validate.py /path/to/UVDoc page1.png page2.png ...

Run convert.py first. This measures work/float16/UVDoc.mlpackage, work/float32/UVDoc.mlpackage and
the compiled model that ships in the app, each with every choice of compute units.

Each page is turned into the 8-bit 488 x 712 network input, and PyTorch and Core ML both get exactly
that image, so the difference between their grids is the conversion error and nothing else. The
grid2d error is given in pixels of a 2000 x 3000 page: grid values span -1...1, so one unit is
1000 px in x and 1500 px in y, and the error of a grid point is |dx| * 1000 or |dy| * 1500.

The script prints one Markdown table, which VALIDATION.md splits into errors and times, and writes
work/validation.json. The errors are the same on every run; the times only mean something when the
machine is doing nothing else.
"""
import argparse
import json
import time
from pathlib import Path

import coremltools as ct
import numpy as np
from PIL import Image

from uvdoc_reference import load_uvdoc, network_input, predict, read_rgb, to_uint8

HERE = Path(__file__).resolve().parent
RESOURCES = HERE.parents[1] / "CopistaKit" / "Sources" / "CopistaKit" / "Resources"
COMPUTE_UNITS = {
    "CPU only": ct.ComputeUnit.CPU_ONLY,
    "CPU + GPU": ct.ComputeUnit.CPU_AND_GPU,
    "CPU + Neural Engine": ct.ComputeUnit.CPU_AND_NE,
    "all": ct.ComputeUnit.ALL,
}
PIXELS_PER_UNIT = np.array([1000, 1500], np.float32).reshape(2, 1, 1)  # x and y, on a 2000 x 3000 page
THRESHOLD = 0.3  # px: float16 ships only if its largest error stays below this
TIMED_RUNS = 30


def pixel_error(grid2d, reference):
    """Per grid point and per axis: the distance to the reference, in px of a 2000 x 3000 page."""
    return (np.abs(grid2d - reference) * PIXELS_PER_UNIT).ravel()


def summary(errors):
    return {"mean": float(np.mean(errors)), "p99": float(np.percentile(errors, 99)), "max": float(np.max(errors))}


def megabytes(folder):
    return sum(f.stat().st_size for f in Path(folder).rglob("*") if f.is_file()) / 1e6


def measure(mlmodel, inputs, references):
    """Errors of a loaded Core ML model against the PyTorch references, and its prediction time."""
    mlmodel.predict({"image": inputs[0]})  # the first prediction also sets the model up
    errors, grid3d_error = [], 0.0
    for image, (grid2d, grid3d) in zip(inputs, references):
        out = mlmodel.predict({"image": image})
        assert out["grid2d"].shape == (1, *grid2d.shape) and out["grid2d"].dtype == np.float32
        assert out["grid3d"].shape == (1, *grid3d.shape) and out["grid3d"].dtype == np.float32
        errors.append(pixel_error(out["grid2d"][0], grid2d))
        grid3d_error = max(grid3d_error, float(np.abs(out["grid3d"][0] - grid3d).max()))
    times = []
    for _ in range(TIMED_RUNS):
        started = time.perf_counter()
        mlmodel.predict({"image": inputs[0]})
        times.append(time.perf_counter() - started)
    return {
        "grid2d_px": summary(np.concatenate(errors)),
        "grid2d_px_max_per_page": [float(e.max()) for e in errors],
        "grid3d_max_abs": grid3d_error,
        "prediction_ms": float(np.median(times)) * 1000,
    }


def main():
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("uvdoc", type=Path, help="a clone of https://github.com/tanguymagne/UVDoc")
    parser.add_argument("pages", type=Path, nargs="+", help="page crops (any size)")
    parser.add_argument("--work", type=Path, default=HERE / "work", help="where convert.py left the packages")
    parser.add_argument("--resources", type=Path, default=RESOURCES, help="where UVDoc.mlmodelc is")
    args = parser.parse_args()

    # PyTorch: the reference grids for the 8-bit input, and how far the unrounded input is from them
    model = load_uvdoc(args.uvdoc)
    inputs, references, rounding_errors = [], [], []
    for page in args.pages:
        exact = network_input(read_rgb(page))
        rounded = to_uint8(exact)
        inputs.append(Image.fromarray(rounded))
        references.append(predict(model, rounded))
        rounding_errors.append(pixel_error(predict(model, exact)[0], references[-1][0]))

    # Core ML: the two packages, and the compiled model as the app loads it
    candidates = [
        ("float16", args.work / "float16" / "UVDoc.mlpackage", ct.models.MLModel),
        ("float32", args.work / "float32" / "UVDoc.mlpackage", ct.models.MLModel),
        ("shipped", args.resources / "UVDoc.mlmodelc", ct.models.CompiledMLModel),
    ]
    rows = []
    for name, path, load in candidates:
        for units_name, units in COMPUTE_UNITS.items():
            row = measure(load(str(path), compute_units=units), inputs, references)
            rows.append({"model": name, "compute_units": units_name, "megabytes": megabytes(path), **row})

    results = {
        "pages": [page.name for page in args.pages],
        "input_rounding_px": summary(np.concatenate(rounding_errors)),
        "models": rows,
    }
    (args.work / "validation.json").write_text(json.dumps(results, indent=2))

    print(f"Pages: {len(args.pages)}; {references[0][0].size * len(args.pages)} grid2d values per row.\n")
    print("| Model | Compute units | mean (px) | p99 (px) | max (px) | grid3d max abs | prediction (ms) | size (MB) |")
    print("|---|---|---|---|---|---|---|---|")
    for row in rows:
        e = row["grid2d_px"]
        print(f"| {row['model']} | {row['compute_units']} | {e['mean']:.4f} | {e['p99']:.4f} | {e['max']:.4f} "
              f"| {row['grid3d_max_abs']:.1e} | {row['prediction_ms']:.1f} | {row['megabytes']:.1f} |")

    float16 = {row["compute_units"]: row["grid2d_px"]["max"] for row in rows if row["model"] == "float16"}
    best, worst = min(float16, key=float16.get), max(float16, key=float16.get)
    choice = "float16" if float16[worst] < THRESHOLD else "float32"
    print(f"\nLargest float16 error: {float16[best]:.4f} px at best ({best}), {float16[worst]:.4f} px at worst "
          f"({worst}). The threshold is {THRESHOLD} px: ship {choice}.")

    r = results["input_rounding_px"]
    print("\nFor scale, PyTorch alone, unrounded float input against the same input rounded to 8 bits: "
          f"mean {r['mean']:.4f}, p99 {r['p99']:.4f}, max {r['max']:.4f} px.")


if __name__ == "__main__":
    main()
