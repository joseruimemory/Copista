"""Convert the UVDoc page-dewarping network (PyTorch) to Core ML and compile it for the app.

    python convert.py /path/to/UVDoc                  # convert both precisions, ship float32
    python convert.py /path/to/UVDoc --ship float16   # ship the other one instead

The network is traced as it is: no layer is rewritten and no custom operator is needed. For each
compute precision the script writes work/<precision>/UVDoc.mlpackage (work/ is git-ignored), and
it compiles the one named by --ship into CopistaKit/Sources/CopistaKit/Resources/UVDoc.mlmodelc.
validate.py measures both packages against PyTorch; VALIDATION.md holds the numbers that decided
which one ships.

Interface of the Core ML model (the Swift code relies on these names and shapes):
    input   image    488 x 712 RGB image; the model divides by 255 itself, so the network sees 0...1
    output  grid2d   Float32, 1 x 2 x 45 x 31
    output  grid3d   Float32, 1 x 3 x 45 x 31
"""
import argparse
import hashlib
import shutil
import subprocess
import time
from pathlib import Path

import coremltools as ct
import numpy as np
import torch

from uvdoc_reference import GRID_SHAPE, IMG_SIZE, load_uvdoc

HERE = Path(__file__).resolve().parent
RESOURCES = HERE.parents[1] / "CopistaKit" / "Sources" / "CopistaKit" / "Resources"
PRECISIONS = {"float16": ct.precision.FLOAT16, "float32": ct.precision.FLOAT32}
SHIPPED = "float32"  # decided by measurement, see VALIDATION.md


def convert(model, precision):
    """Trace the PyTorch model and convert it to an ML Program with the interface described above."""
    width, height = IMG_SIZE
    example = torch.zeros(1, 3, height, width)
    traced = torch.jit.trace(model, example)
    return ct.convert(
        traced,
        convert_to="mlprogram",
        minimum_deployment_target=ct.target.macOS14,
        compute_precision=PRECISIONS[precision],
        inputs=[
            ct.ImageType(
                name="image",
                shape=example.shape,
                color_layout=ct.colorlayout.RGB,
                scale=1 / 255,
                bias=[0, 0, 0],
            )
        ],
        outputs=[
            ct.TensorType(name="grid2d", dtype=np.float32),
            ct.TensorType(name="grid3d", dtype=np.float32),
        ],
    )


def describe(mlmodel, precision, checkpoint):
    """Fill in the metadata that Xcode and Core ML show for the model."""
    mlmodel.short_description = (
        "UVDoc page dewarping: from a photograph of a curved page, predicts a 45 x 31 grid of points "
        "that says where each point of the flat page is in the photograph."
    )
    mlmodel.author = (
        "Floor Verhoeven, Tanguy Magne and Olga Sorkine-Hornung (UVDoc, SIGGRAPH Asia 2023); "
        "converted to Core ML for Copista"
    )
    mlmodel.license = "MIT, https://github.com/tanguymagne/UVDoc"
    mlmodel.input_description["image"] = (
        "The page, stretched to 488 x 712 pixels (RGB, 8 bits per channel). The model scales it to 0...1."
    )
    mlmodel.output_description["grid2d"] = (
        "1 x 2 x 45 x 31. Channel 0 is x and channel 1 is y, both in -1...1 over the input image "
        "(-1 = centre of the first pixel, 1 = centre of the last): the position in the photograph "
        "of each point of a regular 45 x 31 grid laid over the flat page."
    )
    mlmodel.output_description["grid3d"] = (
        "1 x 3 x 45 x 31. The 3D position the network predicts for the same grid points."
    )
    mlmodel.user_defined_metadata["compute_precision"] = precision
    mlmodel.user_defined_metadata["uvdoc_checkpoint_sha256"] = hashlib.sha256(checkpoint.read_bytes()).hexdigest()


def check_interface(mlmodel):
    """Fail loudly if the converted model does not have the interface the Swift code expects."""
    spec = mlmodel.get_spec()
    assert spec.specificationVersion == ct.target.macOS14, spec.specificationVersion  # runs on macOS 14
    (image,) = spec.description.input
    image_type = image.type.imageType
    assert image.name == "image", image.name
    assert (image_type.width, image_type.height) == IMG_SIZE, (image_type.width, image_type.height)
    assert image_type.colorSpace == ct.proto.FeatureTypes_pb2.ImageFeatureType.RGB
    outputs = {o.name: o.type.multiArrayType for o in spec.description.output}
    assert list(outputs) == ["grid2d", "grid3d"], list(outputs)
    for name, channels in (("grid2d", 2), ("grid3d", 3)):
        assert list(outputs[name].shape) == [1, channels, *GRID_SHAPE], list(outputs[name].shape)
        assert outputs[name].dataType == ct.proto.FeatureTypes_pb2.ArrayFeatureType.FLOAT32


def set_aside(path, work):
    """Move an output of an earlier run into work/replaced/ instead of deleting it."""
    if path.exists():
        replaced = work / "replaced" / f"{time.strftime('%Y%m%d-%H%M%S')}-{path.parent.name}-{path.name}"
        replaced.parent.mkdir(parents=True, exist_ok=True)
        shutil.move(path, replaced)


def main():
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("uvdoc", type=Path, help="a clone of https://github.com/tanguymagne/UVDoc")
    parser.add_argument("--ship", choices=PRECISIONS, default=SHIPPED, help="precision compiled into the app")
    parser.add_argument("--work", type=Path, default=HERE / "work", help="where the .mlpackage files go")
    parser.add_argument("--resources", type=Path, default=RESOURCES, help="where UVDoc.mlmodelc goes")
    args = parser.parse_args()

    model = load_uvdoc(args.uvdoc)
    for precision in PRECISIONS:
        mlmodel = convert(model, precision)
        describe(mlmodel, precision, args.uvdoc / "model" / "best_model.pkl")
        check_interface(mlmodel)
        package = args.work / precision / "UVDoc.mlpackage"
        set_aside(package, args.work)
        package.parent.mkdir(parents=True, exist_ok=True)
        mlmodel.save(str(package))
        print(f"{precision}: saved {package}")

    # coremlcompiler names its output after the package: <output folder>/UVDoc.mlmodelc. It is run
    # with an output folder inside work/ and the result is moved afterwards, because it failed with
    # a permission error when the output folder was on another volume than the package.
    staging = args.work / "compiled"
    set_aside(staging / "UVDoc.mlmodelc", args.work)
    staging.mkdir(parents=True, exist_ok=True)
    package = args.work / args.ship / "UVDoc.mlpackage"
    subprocess.run(["xcrun", "coremlcompiler", "compile", str(package), str(staging)], check=True)
    args.resources.mkdir(parents=True, exist_ok=True)
    set_aside(args.resources / "UVDoc.mlmodelc", args.work)
    shutil.move(staging / "UVDoc.mlmodelc", args.resources / "UVDoc.mlmodelc")
    print(f"shipped {args.ship}: {args.resources / 'UVDoc.mlmodelc'}")


if __name__ == "__main__":
    main()
