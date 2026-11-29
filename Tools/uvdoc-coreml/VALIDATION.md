# Validation of the Core ML conversion

Measured on 24 November 2026 on a MacBook Pro with an Apple M4 Pro, macOS 26.5.2 and Xcode 26.6,
with the packages of `requirements.txt` (coremltools 9.0, torch 2.7.0). UVDoc was at commit
`4c9b82b`; its `model/best_model.pkl` has SHA-256
`7e90861b8a516eb4bc51f84bd889cb77275743d2d1d3ca8091951ec9f2b7da23`.

## Result

**The model ships in float32.** Its grid is within 0.004 px of PyTorch's, on a page of
2000 x 3000 px. In float16 the grid is off by 0.37 px where Core ML runs it best and by 16.7 px
where it runs it worst, and the limit set for float16 was 0.3 px.

| | float16 | float32 (shipped) |
|---|---|---|
| Largest error, CPU + GPU | 0.365 px | 0.004 px |
| Largest error, all compute units | 1.58 px | 0.004 px |
| Size | 16.1 MB | 32.1 MB |
| One prediction, CPU + GPU | 8.2 ms | 8.8 ms |
| One prediction, all compute units | 5.1 ms | 8.8 ms |

## Method

Eight page crops photographed with an overhead book scanner, six of about 2000 x 3000 px and two
of about 1700 x 2540 px. Each is stretched to 488 x 712 with `INTER_AREA` and rounded to 8 bits,
and PyTorch (float32, on the CPU) and Core ML are given that same image, so the difference between
their answers is the conversion error and nothing else.

The error of `grid2d` is in pixels of a 2000 x 3000 page: grid values run from -1 to 1, so it is
|dx| x 1000 and |dy| x 1500. The table pools the 22 320 values of the eight pages (8 x 2 x 45 x 31).
For `grid3d` it is the largest absolute difference.

## Errors

From `validate.py`. These do not change from run to run.

| Model | Compute units | mean (px) | p99 (px) | max (px) | grid3d max abs |
|---|---|---|---|---|---|
| float16 | CPU only | 2.0919 | 9.3429 | 16.6729 | 7.2e-03 |
| float16 | CPU + GPU | 0.0717 | 0.2533 | 0.3653 | 3.3e-04 |
| float16 | CPU + Neural Engine | 0.2720 | 0.9264 | 1.5814 | 1.1e-03 |
| float16 | all | 0.2720 | 0.9264 | 1.5814 | 1.1e-03 |
| float32 | CPU only | 0.0001 | 0.0005 | 0.0011 | 6.0e-07 |
| float32 | CPU + GPU | 0.0003 | 0.0013 | 0.0037 | 1.5e-06 |
| float32 | CPU + Neural Engine | 0.0001 | 0.0005 | 0.0011 | 6.0e-07 |
| float32 | all | 0.0003 | 0.0013 | 0.0037 | 1.5e-06 |

`validate.py` also measures the compiled `UVDoc.mlmodelc` in the app's resources, loaded as the app
loads it (its `shipped` rows): the four rows are the same as those of float32.

Core ML's compute plan says where each model runs. Given all compute units, float32 runs on the
GPU and float16 on the Neural Engine. The Neural Engine only computes in float16, so "CPU + Neural
Engine" sends float32 to the CPU.

## Why float16 fails

- On the GPU it sits on the limit of the number format. Between 0.5 and 1, float16 numbers are
  2^-11 apart, so storing a y coordinate in float16 moves it by up to 2^-12 x 1500 = 0.366 px.
  Rounding PyTorch's own grids to float16 costs exactly that. A model that computes its answer in
  float16 cannot stay under 0.3 px.
- On the Neural Engine (1.6 px) and on the CPU (16.7 px) the error is spread over the whole grid
  like noise, which points to rounding that adds up through the 47 convolutions, differently in
  each implementation. The app cannot rely on which one Core ML picks.

## Size and time

| | Size | CPU only | CPU + GPU | CPU + Neural Engine | all |
|---|---|---|---|---|---|
| float16 | 16.1 MB | 12.7 ms | 8.2 ms | 5.3 ms | 5.1 ms |
| float32 | 32.1 MB | 20.7 ms | 8.8 ms | 20.4 ms | 8.8 ms |

The time is the median of 30 predictions called from Python by `validate.py`, on a quiet machine;
two runs agreed within 0.6 ms. Called from Swift, the shipped model takes the same: 8.8 ms on the
GPU and 20 ms on the CPU. The times depend on what else the machine is doing: in two runs made
while another program kept twelve cores busy, float32 took 70 to 190 ms on the CPU and 11 to 33 ms
on the GPU.

## Other checks

- `uvdoc_reference.py` reproduces, pixel for pixel, the eight flattened pages made earlier by the
  Python prototype of this pipeline, whose results were judged before the app was written.
  torch 2.7.0, used here, and torch 2.15.0, used by the prototype, give bit-identical grids on the
  eight pages.
- Running `convert.py` twice gives byte-identical `weight.bin` and `model.mil`.
- Loaded from Swift with `MLModel(contentsOf:)`, the shipped model is within 1.5e-6 (0.002 px) of
  the PyTorch grids in the test fixtures, with each choice of compute units.

## What the input does to the grid

The conversion error is small next to what the preparation of the input does. Same eight pages,
PyTorch only; each row is the distance, in the same pixels, to the grid of the 8-bit `INTER_AREA`
input used above.

| Network input made with | mean | p99 | max |
|---|---|---|---|
| `INTER_AREA`, not rounded to 8 bits (what the Python prototype did) | 0.13 | 0.81 | 1.36 |
| Core Graphics, interpolation quality medium | 0.21 | 1.14 | 1.93 |
| vImage, high-quality resampling | 0.79 | 4.00 | 7.74 |
| Core Graphics, interpolation quality high (its default) | 2.43 | 13.39 | 26.61 |
| Core ML's own scaling of a larger image (scale to fill) | 2.98 | 19.38 | 29.11 |

The first row is printed by `validate.py`: a Core ML image input carries 8 bits per channel, and
that alone moves the grid by up to 1.4 px from the prototype's. The other rows were measured once,
with scripts that are not in the repository. They are why the page should be reduced with an area
average before it is handed to Core ML.

## Commands

```sh
cd Tools/uvdoc-coreml
python3.12 -m venv .venv && .venv/bin/pip install -r requirements.txt
.venv/bin/python convert.py "$UVDOC"
.venv/bin/python validate.py "$UVDOC" "$PAGES"/*.png
.venv/bin/python make_fixtures.py "$UVDOC" --curved "$PAGES/<curved page>.png" --mild "$PAGES/<flatter page>.png"
```

`$UVDOC` is the UVDoc clone and `$PAGES` a folder with the eight page crops, which are not in the
repository.
