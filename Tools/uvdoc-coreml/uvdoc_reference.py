"""PyTorch reference for UVDoc: model loading, network input and the reference unwarp.

Shared by convert.py, validate.py and make_fixtures.py. It needs only torch, numpy and OpenCV.

Conventions used everywhere in this folder:
- images are numpy arrays, height x width x 3, RGB;
- the network input is 488 wide x 712 high, values in 0...1;
- grid2d is 2 x 45 x 31 (channel 0 = x, channel 1 = y), in -1...1 over the input image: the value at
  grid row i, column j says where in the warped page the flat page takes that point from.
"""
import importlib.util
import sys
from pathlib import Path

import cv2
import numpy as np
import torch
import torch.nn.functional as F

IMG_SIZE = (488, 712)  # width, height of the network input (UVDoc utils.py)
GRID_SHAPE = (45, 31)  # rows, columns of the predicted grid


def load_uvdoc(repo):
    """Return UVDocnet in eval mode, with the trained weights that ship in a UVDoc clone."""
    repo = Path(repo)
    sys.dont_write_bytecode = True  # leave no .pyc files in the UVDoc clone
    spec = importlib.util.spec_from_file_location("uvdoc_model", repo / "model.py")
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    model = module.UVDocnet(num_filter=32, kernel_size=5)
    # The checkpoint is a dict of tensors; with weights_only torch refuses to unpickle anything else.
    state = torch.load(repo / "model" / "best_model.pkl", map_location="cpu", weights_only=True)
    model.load_state_dict(state["model_state"])
    return model.eval()


def read_rgb(path):
    """Read an image file as RGB uint8."""
    bgr = cv2.imread(str(path), cv2.IMREAD_COLOR)
    if bgr is None:
        raise FileNotFoundError(path)
    return cv2.cvtColor(bgr, cv2.COLOR_BGR2RGB)


def write_rgb(path, rgb):
    """Write an RGB uint8 image as PNG (lossless, maximum compression)."""
    cv2.imwrite(str(path), cv2.cvtColor(rgb, cv2.COLOR_RGB2BGR), [cv2.IMWRITE_PNG_COMPRESSION, 9])


def network_input(rgb):
    """The reference network input: the page stretched to 488 x 712 with INTER_AREA, float32 in 0...1."""
    return cv2.resize(rgb.astype(np.float32) / 255, IMG_SIZE, interpolation=cv2.INTER_AREA)


def to_uint8(image):
    """Round a 0...1 float image to 8 bits, which is all a Core ML image input can carry."""
    return np.rint(image * 255).clip(0, 255).astype(np.uint8)


def predict(model, net_input):
    """Run the network on a 712 x 488 x 3 input (uint8, or float in 0...1).

    Returns (grid2d, grid3d) as float32 arrays of shape 2 x 45 x 31 and 3 x 45 x 31.
    """
    if net_input.dtype == np.uint8:
        net_input = net_input.astype(np.float32) / 255
    with torch.no_grad():
        grid2d, grid3d = model(torch.from_numpy(net_input.transpose(2, 0, 1))[None])
    return grid2d[0].numpy(), grid3d[0].numpy()


def unwarp(rgb, grid2d):
    """The reference unwarp of an RGB uint8 image with a 2 x 45 x 31 grid.

    The grid is upsampled to the image size and the image is sampled with it, both bilinear with
    align_corners=True; samples that fall outside the image are black. Returns RGB uint8.
    """
    height, width = rgb.shape[:2]
    image = torch.from_numpy((rgb.astype(np.float32) / 255).transpose(2, 0, 1))[None]
    with torch.no_grad():
        grid = F.interpolate(torch.from_numpy(grid2d)[None], size=(height, width), mode="bilinear", align_corners=True)
        flat = F.grid_sample(image, grid.permute(0, 2, 3, 1), mode="bilinear", align_corners=True)
    return (flat[0].numpy().transpose(1, 2, 0) * 255).clip(0, 255).astype(np.uint8)
