# unsloth-flake

Nix flake 开发环境，用来跑 Unsloth Studio（NixOS 上）。

主要是解决 NixOS 上跑 Unsloth Studio 碰到的各种库依赖问题：CUDA、FFmpeg、libstdc++ 这些。

编写时间：2026-04-26

## 遇到的问题和解决

1. nix 的 torch-bin 覆盖了 pip 装的 torch，导致 CUDA 不可用
   - 解决：通过 PYTHONPATH 让 studio venv 的包优先加载，绕过 nix 的 torch-bin

2. libstdc++.so.6 找不到
   - 解决：在 LD_LIBRARY_PATH 的 makeLibraryPath 里加上 pkgs.gcc.cc.lib

3. libcuda.so 找不到
   - 解决：LD_LIBRARY_PATH 加上 /run/opengl-driver/lib（NixOS 上 NVIDIA 驱动用户空间库的位置）

4. FFmpeg 库缺失，torchcodec 加载失败，数据集格式检查接口返回 500
   - 解决：在 makeLibraryPath 和 packages 里加上 pkgs.ffmpeg，让 libavutil.so.60 等库进入 LD_LIBRARY_PATH

5. 前端树懒 logo 图片加载不出来（URL 里有空格没编码）
   - 解决：在启动脚本里把 JS 中的 /Sloth emojis/ 替换成 /Sloth%20emojis/
