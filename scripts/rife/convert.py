"""Convert official Practical-RIFE archives. See Models/README.md for provenance.
Inference blocks adapted from IFNet_HDv3, copyright (c) 2021 hzwer (MIT, Models/LICENSE).
"""
from pathlib import Path
from zipfile import ZipFile
import io
import hashlib
import sys

import torch
from torch import nn
import torch.nn.functional as F
import coremltools as ct

ARCHIVES = {
    "425": "e84366c23e0eb1a637a55aad2e4f3442ec2bf4c388043b4aabbf590be289e6e8",
    "426": "c2452dd2b244947d4be580156bbead60d6b72af5736860f7d6b3f99648c9c4cc",
}

def conv(in_planes, out_planes, kernel_size=3, stride=1, padding=1, dilation=1):
    return nn.Sequential(
        nn.Conv2d(in_planes, out_planes, kernel_size=kernel_size, stride=stride,
                  padding=padding, dilation=dilation, bias=True),
        nn.LeakyReLU(0.2, True)
    )

class Head(nn.Module):
    def __init__(self):
        super(Head, self).__init__()
        self.cnn0 = nn.Conv2d(3, 16, 3, 2, 1)
        self.cnn1 = nn.Conv2d(16, 16, 3, 1, 1)
        self.cnn2 = nn.Conv2d(16, 16, 3, 1, 1)
        self.cnn3 = nn.ConvTranspose2d(16, 4, 4, 2, 1)
        self.relu = nn.LeakyReLU(0.2, True)

    def forward(self, x, feat=False):
        x0 = self.cnn0(x)
        x = self.relu(x0)
        x1 = self.cnn1(x)
        x = self.relu(x1)
        x2 = self.cnn2(x)
        x = self.relu(x2)
        x3 = self.cnn3(x)
        if feat:
            return [x0, x1, x2, x3]
        return x3

class ResConv(nn.Module):
    def __init__(self, c, dilation=1):
        super(ResConv, self).__init__()
        self.conv = nn.Conv2d(c, c, 3, 1, dilation, dilation=dilation, groups=1\
)
        self.beta = nn.Parameter(torch.ones((1, c, 1, 1)), requires_grad=True)
        self.relu = nn.LeakyReLU(0.2, True)

    def forward(self, x):
        return self.relu(self.conv(x) * self.beta + x)

class IFBlock(nn.Module):
    def __init__(self, in_planes, c=64):
        super(IFBlock, self).__init__()
        self.conv0 = nn.Sequential(
            conv(in_planes, c//2, 3, 2, 1),
            conv(c//2, c, 3, 2, 1),
            )
        self.convblock = nn.Sequential(
            ResConv(c),
            ResConv(c),
            ResConv(c),
            ResConv(c),
            ResConv(c),
            ResConv(c),
            ResConv(c),
            ResConv(c),
        )
        self.lastconv = nn.Sequential(
            nn.ConvTranspose2d(c, 4*13, 4, 2, 1),
            nn.PixelShuffle(2)
        )

    def forward(self, x, flow=None, scale=1):
        x = F.interpolate(x, scale_factor= 1. / scale, mode="bilinear", align_corners=False, recompute_scale_factor=True)
        if flow is not None:
            flow = F.interpolate(flow, scale_factor= 1. / scale, mode="bilinear", align_corners=False, recompute_scale_factor=True) * 1. / scale
            x = torch.cat((x, flow), 1)
        feat = self.conv0(x)
        feat = self.convblock(feat)
        tmp = self.lastconv(feat)
        tmp = F.interpolate(tmp, scale_factor=scale, mode="bilinear", align_corners=False, recompute_scale_factor=True)
        flow = tmp[:, :4] * scale
        mask = tmp[:, 4:5]
        feat = tmp[:, 5:]
        return flow, mask, feat

class IFNet(nn.Module):
    def __init__(self, lite):
        super(IFNet, self).__init__()
        self.block0 = IFBlock(7+8, c=192)
        self.block1 = IFBlock(8+4+8+8, c=128)
        self.block2 = IFBlock(8+4+8+8, c=96)
        self.block3 = IFBlock(8+4+8+8, c=64)
        self.block4 = IFBlock(8+4+8+8, c=24 if lite else 32)
        self.encode = Head()
        self.scales = [32, 16, 8, 4, 1] if lite else [16, 8, 4, 2, 1]

    def forward(self, first, second, t):
        h, w = first.size(2), first.size(3)
        x = torch.arange(w, dtype=torch.float32).reshape(1, 1, 1, -1)
        y = torch.arange(h, dtype=torch.float32).reshape(1, 1, -1, 1)

        def warp(image, offset):
            u = (x + offset[:, :1]) * 2.0 / (w - 1) - 1.0
            v = (y + offset[:, 1:2]) * 2.0 / (h - 1) - 1.0
            grid = torch.cat([u, v], dim=1).permute(0, 2, 3, 1)
            return F.grid_sample(image, grid, padding_mode="border", align_corners=True)

        a = torch.cat([first, self.encode(first)], dim=1)
        b = torch.cat([second, self.encode(second)], dim=1)
        time = t + first[:, :1] * 0
        inputs = torch.cat([first, second, a[:, 3:], b[:, 3:], time], dim=1)
        flow, mask, features = self.block0(inputs, scale=self.scales[0])
        for block, scale in zip([self.block1, self.block2, self.block3, self.block4], self.scales[1:]):
            left, right = warp(a, flow[:, :2]), warp(b, flow[:, 2:])
            inputs = torch.cat([left[:, :3], right[:, :3], left[:, 3:], right[:, 3:],
                                time, mask, features], dim=1)
            delta, mask, features = block(inputs, flow, scale)
            flow = flow + delta
        alpha = torch.sigmoid(mask)
        result = warp(first, flow[:, :2]) * alpha + warp(second, flow[:, 2:]) * (1 - alpha)
        return result.clamp(0, 1) * 255.0


@torch.no_grad()
def convert(version, archive):
    assert hashlib.sha256(archive.read_bytes()).hexdigest() == ARCHIVES[version]
    with ZipFile(archive) as z:
        data = z.read("train_log/flownet.pkl")
    state = torch.load(io.BytesIO(data), map_location="cpu", weights_only=True)
    lite = version == "425"
    net = IFNet(lite).eval()
    net.load_state_dict({k: state["module." + k] for k in net.state_dict()}, strict=True)
    sizes = [(256, 128), (640, 384), (896, 512), (1280, 768)]
    if not lite:
        sizes += [(1920, 1088)]
    shapes = [(1, 3, h, w) for a, b in sizes for w, h in [(a, b), (b, a)]]
    shapes += [(1, 3, 512, 512)]
    example = (torch.rand(shapes[0]), torch.rand(shapes[0]), torch.full((1, 1, 1, 1), 0.25))
    traced = torch.jit.trace(net, example, check_trace=False)
    portrait = (example[0].transpose(2, 3), example[1].transpose(2, 3), example[2])
    torch.testing.assert_close(traced(*portrait), net(*portrait))
    model = ct.convert(
        traced, convert_to="mlprogram", minimum_deployment_target=ct.target.iOS18,
        inputs=[ct.ImageType(name=name, shape=ct.EnumeratedShapes(shapes=shapes), scale=1/255)
                for name in ("first", "second")] + [ct.TensorType(name="t", shape=(1, 1, 1, 1))],
        outputs=[ct.ImageType(name="frame")],
        compute_precision=ct.transform.FP16ComputePrecision(
            op_selector=lambda op: op.op_type not in ("resample", "real_div", "range_1d")),
        skip_model_load=True)
    model.author = "hzwer · MotionFX Core ML conversion"
    model.license = Path("Models/LICENSE").read_text()
    model.short_description = "Practical-RIFE " + ("4.25 Lite" if lite else "4.26")
    model.save(f"Models/RIFE{version}.mlpackage")


if __name__ == "__main__":
    torch.manual_seed(42)
    torch.set_num_threads(2)
    for version in ARCHIVES:
        convert(version, Path(sys.argv[1]) / f"official{version}.zip")
