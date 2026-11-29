"""Write the UVDoc fixtures for the Swift tests of CopistaKit.

    python make_fixtures.py /path/to/UVDoc --curved strongly_curved_page.png --mild flatter_page.png

Everything is computed with PyTorch, the same way as the reference pipeline; Core ML is not involved.
The README.md next to the fixtures describes every file and the exact steps; keep the two in step.

- mild: the network alone. The 8-bit network input made from the full-size page crop, and the two
  grids PyTorch predicts for it.
- curved: every stage. The page crop is first reduced to 600 px wide, and that reduced page is the
  start of a complete run: page -> network input -> grids -> flat page.
"""
import argparse
from pathlib import Path

import cv2
import numpy as np

from uvdoc_reference import load_uvdoc, network_input, predict, read_rgb, to_uint8, unwarp, write_rgb

HERE = Path(__file__).resolve().parent
FIXTURES = HERE.parents[1] / "CopistaKit" / "Tests" / "CopistaKitTests" / "Fixtures" / "uvdoc"
PAGE_WIDTH = 600  # width of the reduced page of the complete run


def write_grids(out, name, grid2d, grid3d):
    """Raw little-endian Float32, C order: channel, then grid row, then grid column."""
    grid2d.astype("<f4").tofile(out / f"{name}-grid2d.f32")
    grid3d.astype("<f4").tofile(out / f"{name}-grid3d.f32")


def main():
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("uvdoc", type=Path, help="a clone of https://github.com/tanguymagne/UVDoc")
    parser.add_argument("--curved", type=Path, required=True, help="page crop with strong curvature")
    parser.add_argument("--mild", type=Path, required=True, help="a different, flatter page crop")
    parser.add_argument("--out", type=Path, default=FIXTURES, help="where the fixtures go")
    args = parser.parse_args()
    args.out.mkdir(parents=True, exist_ok=True)
    model = load_uvdoc(args.uvdoc)

    # mild: network input from the full-size crop, rounded to 8 bits, and the grids for that image
    net_input = to_uint8(network_input(read_rgb(args.mild)))
    write_rgb(args.out / "mild-input.png", net_input)
    write_grids(args.out, "mild", *predict(model, net_input))

    # curved: reduce the crop, then run the whole pipeline from the reduced page
    crop = read_rgb(args.curved)
    height = round(crop.shape[0] * PAGE_WIDTH / crop.shape[1])
    page = cv2.resize(crop, (PAGE_WIDTH, height), interpolation=cv2.INTER_AREA)
    net_input = to_uint8(network_input(page))
    grid2d, grid3d = predict(model, net_input)
    write_rgb(args.out / "curved-page.png", page)
    write_rgb(args.out / "curved-input.png", net_input)
    write_grids(args.out, "curved", grid2d, grid3d)
    write_rgb(args.out / "curved-flat-ref.png", unwarp(page, grid2d))

    total = 0
    for path in sorted(args.out.iterdir()):
        total += path.stat().st_size
        print(f"{path.stat().st_size:>9}  {path.name}")
    print(f"{total:>9}  total")


if __name__ == "__main__":
    main()
