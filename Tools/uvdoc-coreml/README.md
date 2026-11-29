# UVDoc to Core ML

Copista flattens photographed book pages with [UVDoc](https://github.com/tanguymagne/UVDoc), a
neural network that looks at a page and predicts a grid of points describing its curvature. This
folder converts the published PyTorch network, with its trained weights, into the Core ML model
that ships in the app, checks the conversion against PyTorch, and writes the fixtures for the
Swift tests.

| File | What it does |
|---|---|
| `convert.py` | PyTorch to ML Program (`work/<precision>/UVDoc.mlpackage`), then compiles the shipped precision to `CopistaKit/Sources/CopistaKit/Resources/UVDoc.mlmodelc` |
| `validate.py` | Runs PyTorch and Core ML on page crops and reports the error in pixels, the time and the size |
| `make_fixtures.py` | Writes `CopistaKit/Tests/CopistaKitTests/Fixtures/uvdoc/` |
| `uvdoc_reference.py` | The PyTorch reference the three scripts share: model loading, network input, unwarp |
| `VALIDATION.md` | The measurements, and why the model ships in float32 |

## The model

| | Name | Type |
|---|---|---|
| input | `image` | 488 x 712 RGB image, 8 bits per channel. The model divides by 255 itself. |
| output | `grid2d` | Float32, 1 x 2 x 45 x 31. Channel 0 = x, channel 1 = y, in -1...1 over the input image. |
| output | `grid3d` | Float32, 1 x 3 x 45 x 31. The 3D shape the network predicts for the same points. |

It is an ML Program for macOS 14 or later, computed in float32. Lay a regular grid of 45 rows and
31 columns over the flat page: `grid2d` gives, for each of its points, the place in the photograph
where that point is. The app enlarges the grid to the page size and samples the photograph with
it, both by bilinear interpolation with aligned corners; `Fixtures/uvdoc/README.md` in the tests
spells the steps out.

Three things to know when calling it:

- Give it an image that is already 488 x 712, reduced from the page with an area average (OpenCV
  `INTER_AREA`). The network is sensitive to how the page is reduced: letting Core ML scale the
  page itself moves the grid by 3 px on average, and by up to 29 px, on a 2000 x 3000 page.
- Read the outputs through their `strides` or subscripts. Core ML pads each grid row to 32
  numbers, so the `MLMultiArray` is not a contiguous block of 2 x 45 x 31 values.
- With all compute units Core ML runs it on the GPU (9 ms per page on an M4 Pro); on the CPU alone
  it takes 20 ms. The Neural Engine is never used, because it only computes in float16.

The network is converted as published: `convert.py` traces it and coremltools translates every
layer by itself. Nothing is rewritten and there is no custom operator. What coremltools does on
the way keeps the arithmetic the same: batch normalisation is folded into the preceding
convolution, the single-parameter PReLU becomes a leaky ReLU with the learned slope, and
reflection padding becomes a separate `pad` operation (one of them shared by the two output heads).

## Running it again

It needs a Mac with Xcode (for `xcrun coremlcompiler`) and Python 3.12.

```sh
git clone https://github.com/tanguymagne/UVDoc ~/UVDoc   # anywhere outside this repository
cd Tools/uvdoc-coreml
python3.12 -m venv .venv
.venv/bin/pip install -r requirements.txt

.venv/bin/python convert.py ~/UVDoc
.venv/bin/python validate.py ~/UVDoc path/to/page-crops/*.png
.venv/bin/python make_fixtures.py ~/UVDoc --curved a-curved-page.png --mild a-flatter-page.png
```

The trained weights come with the UVDoc repository (`model/best_model.pkl`); commit `4c9b82b` was
used. The scripts only read from the clone. `.venv/` and `work/` are git-ignored. `convert.py`
moves the packages and the compiled model of an earlier run to `work/replaced/` instead of deleting
them.

`convert.py` always builds both precisions, so that `validate.py` can compare them, and ships
float32. `--ship float16` would ship the other one; `VALIDATION.md` says why that is not done.

The page crops are not in the repository. `make_fixtures.py` run on other pages writes other
fixtures: the values quoted in the fixtures' README, and any the Swift tests rely on, belong to
the two pages that README names.

## Credit and licence

UVDoc is the work of Floor Verhoeven, Tanguy Magne and Olga Sorkine-Hornung (ETH Zurich). Its code
and trained weights are published under the MIT licence, copyright (c) 2023 Tanguy Magne.
`UVDoc.mlmodelc` contains those weights, converted, and is distributed under the same licence;
its text is in `CopistaKit/Sources/CopistaKit/Resources/UVDoc-LICENSE.txt`.

> Floor Verhoeven, Tanguy Magne and Olga Sorkine-Hornung. 2023. UVDoc: Neural Grid-based Document
> Unwarping. In SIGGRAPH Asia 2023 Conference Papers. ACM.
> https://doi.org/10.1145/3610548.3618174

```bibtex
@inproceedings{UVDoc,
  title     = {{UVDoc}: Neural Grid-based Document Unwarping},
  author    = {Floor Verhoeven and Tanguy Magne and Olga Sorkine-Hornung},
  booktitle = {SIGGRAPH ASIA, Technical Papers},
  year      = {2023},
  url       = {https://doi.org/10.1145/3610548.3618174}
}
```
