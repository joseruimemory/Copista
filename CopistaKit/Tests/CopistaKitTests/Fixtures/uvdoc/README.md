# UVDoc fixtures

Reference data for the page-flattening tests. Everything here was computed with PyTorch, from the
published UVDoc network and weights, by `Tools/uvdoc-coreml/make_fixtures.py`. Core ML took no
part in it, so these files check the converted model and the Swift image code independently.

There are two pages. `mild` is a gently curved page and tests the network alone. `curved` is a
strongly curved page and is one complete run, where each file is computed from the previous one:

    curved-page.png  ->  curved-input.png  ->  curved-grid2d.f32  ->  curved-flat-ref.png
            (downscale)              (network)                (remap of curved-page.png)

## Files

| File | Content |
|---|---|
| `mild-input.png` | 488 x 712. The network input made from a full-size page crop (1895 x 3000). |
| `mild-grid2d.f32` | 2 x 45 x 31 Float32. What the network answers for `mild-input.png`. |
| `mild-grid3d.f32` | 3 x 45 x 31 Float32. Its second output for the same image. |
| `curved-page.png` | 600 x 856. A page crop (2118 x 3022) reduced to 600 px wide. |
| `curved-input.png` | 488 x 712. The network input made from `curved-page.png`. |
| `curved-grid2d.f32` | 2 x 45 x 31 Float32. What the network answers for `curved-input.png`. |
| `curved-grid3d.f32` | 3 x 45 x 31 Float32. Its second output for the same image. |
| `curved-flat-ref.png` | 600 x 856. `curved-page.png` flattened with `curved-grid2d.f32`. |

The PNG files are 8-bit RGB, without alpha and without a colour profile. Their pixel values are
the data: read them without colour matching.

## Byte layout of the .f32 files

Raw IEEE 754 single-precision numbers, little-endian, no header, in C order: channel, then grid
row (0...44, top to bottom), then grid column (0...30, left to right). The value of channel `c`,
row `i`, column `j` is number `(c * 45 + i) * 31 + j` of the file, at byte offset 4 times that.
There is no batch dimension.

- `*-grid2d.f32`: 2 x 45 x 31 = 2790 numbers, 11 160 bytes. Channel 0 is x, channel 1 is y.
- `*-grid3d.f32`: 3 x 45 x 31 = 4185 numbers, 16 740 bytes.

To check a reader, in `curved-grid2d.f32`: number 0 (x of the top-left point) is -0.935771,
number 30 (x of the top-right point) is 0.970225, number 1395 (y of the top-left point) is
-0.934727. In `mild-grid2d.f32`, number 0 is -0.945118.

## How each file was computed

1. **`curved-page.png`**: the 8-bit page crop reduced to 600 x 856 with OpenCV `INTER_AREA`.
2. **`*-input.png`**: the page divided by 255, stretched to 488 x 712 with `INTER_AREA` (the
   aspect ratio is not kept), multiplied by 255 and rounded to the nearest integer. For `curved`
   the page is `curved-page.png`; for `mild` it is the full-size crop, which is not included.
   When reducing, `INTER_AREA` is an area-weighted average, one axis at a time: output pixel `k`
   covers the source interval from `k * s` to `(k + 1) * s`, where `s` = source size / output size,
   and every source pixel counts in proportion to the part of it inside that interval.
3. **`*-grid2d.f32`, `*-grid3d.f32`**: the network (float32, on the CPU) applied to the input
   divided by 255, as a 1 x 3 x 712 x 488 RGB tensor. Its outputs are 1 x 2 x 45 x 31 and
   1 x 3 x 45 x 31.
4. **`curved-flat-ref.png`**, from `curved-page.png` (width W = 600, height H = 856) and
   `curved-grid2d.f32`:
   1. The grid is enlarged from 45 x 31 to H x W by bilinear interpolation with aligned corners:
      output pixel (row `r`, column `c`) reads the grid at row `r * 44 / (H - 1)`, column
      `c * 30 / (W - 1)`.
   2. Each output pixel now has a pair (x, y). It takes its colour from the page at column
      `(x + 1) / 2 * (W - 1)`, row `(y + 1) / 2 * (H - 1)`, by bilinear interpolation of the four
      neighbours, computed on the pixel values divided by 255. A neighbour outside the page
      counts as black.
   3. The result is multiplied by 255, limited to 0...255 and truncated to 8 bits. It is not
      rounded.

   In PyTorch, steps 1 and 2 are `F.interpolate(grid, size=(H, W), mode="bilinear",
   align_corners=True)` and `F.grid_sample(page, grid, mode="bilinear", padding_mode="zeros",
   align_corners=True)`.

## What a comparison should find

Measured on an Apple M4 Pro, macOS 26.5.

- **Network.** `UVDoc.mlmodelc` on `*-input.png`, against the `.f32` files: the largest difference
  is 1.5e-6 for `grid2d` and 1.3e-6 for `grid3d` on the GPU, 7e-7 on the CPU. A tolerance of 1e-4,
  which is 0.15 px on a page 3000 px high, leaves plenty of room. Read the output through its
  `strides` or its subscript: on this Mac Core ML pads each grid row to 32 numbers (strides 2880,
  1440, 32, 1), so the array is not 2790 contiguous values.
- **Downscale.** An area-weighted average written from the description in step 2, in Float32 or
  in Float64, gives `curved-input.png` exactly.
- **Remap.** Step 4 written again without PyTorch, in Float32 or in Float64, differs from
  `curved-flat-ref.png` in 0.08 % of the values, by 1 level up or down. If it rounds where the
  reference truncates, every value is the reference's or 1 above it, half of each. So no value
  should differ by more than 1. Getting a convention wrong is far outside that: without aligned
  corners the mean difference is 7.8 levels (largest 109) if the mistake is in the sampling, and
  36.8 (largest 237) if it is in the enlargement of the grid.
- **Complete run.** With the grid Core ML predicts in place of `curved-grid2d.f32`, 0.2 % of the
  values of the flat page change, by 1 level.

Every grid point of this page falls inside the image, so the files do not test the rule that
samples outside the page are black.

## One difference from the Python script

The pipeline was first validated with a Python script that gives the network the unrounded
result of step 2. A Core ML image input carries 8 bits per channel, so here step 2 rounds, and the
grids and the flat page are those of the rounded image: that is the pipeline the app runs.
Skipping the rounding moves the grid by up to 0.25 px of this page (0.04 px on average) and
changes the flat page by 1.5 levels on average (largest 48).

## The pages

Two pages of the *Jornal Horticolo-Agricola*, photographed with an overhead book scanner:
page 352, of October 1900, for `curved`, and a page of an alphabetical index for `mild`.
