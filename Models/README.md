# MotionFX on-demand Core ML models

Converted from [Practical-RIFE's official model table and MIT license statement](https://github.com/hzwer/Practical-RIFE/tree/078503b76628e448e5a69b6a592476e088a648e5). Copyright (c) 2021 hzwer. See LICENSE and the license embedded in both packages.

| Archive | Source | Core ML package | Scale list |
|---|---|---|---|
| official425.zip | [4.25 lite](https://drive.google.com/file/d/1zlKblGuKNatulJNFf5jdB-emp9AqGK05/view) | RIFE425.mlpackage | 32,16,8,4,1 |
| official426.zip | [4.26](https://drive.google.com/file/d/1gViYvvQrtETBgU1w8axZSsr7YUuw31uy/view) | RIFE426.mlpackage | 16,8,4,2,1 |

Use Python 3.12, torch 2.7.1 (CPU), numpy 1.26.4 and coremltools 9.0.
From the repository root run `python scripts/rife/convert.py /path/to/archives` with the two named ZIPs.
Only the tensor state is read from each pinned archive. The converters use RGB image inputs, a scalar tensor t and an RGB image output, with FP16 convolutions and FP32 resampling. The supported inference dimensions are enumerated in convert.py. 256×128 and its transpose are small test sizes. The output uses 8-bit channels. Do not claim end-to-end HDR or native 4K inference.

These files are outside the iOS target. Pin the Git revision and regenerate the package and file digests in RIFEModelManager when updating them. The Core ML toolchain generates new manifest UUIDs on conversion.
