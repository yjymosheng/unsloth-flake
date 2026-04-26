# Unsloth Studio 在 NixOS 上的部署笔记

环境：NixOS 25.11 + Nix Flake dev shell + RTX 3050 Ti (sm\_86) + NVIDIA Driver 580.142 + CUDA 13.0

***

## 1. 初始问题：`unsloth studio setup` 报 venv 不存在

### 现象

```
python         venv not found at /home/mosheng/.unsloth/studio/unsloth_studio
               Run install.sh first to create the environment:
               curl -fsSL https://unsloth.ai/install.sh | sh
```

### 原因

`unsloth studio setup` 和 `install.sh` 是两个不同的东西：

| 命令                     | 作用                                                                                     |
| ---------------------- | -------------------------------------------------------------------------------------- |
| `install.sh`           | 创建 `~/.unsloth/studio/unsloth_studio` venv，安装 PyTorch + unsloth，然后调用 `studio/setup.sh` |
| `unsloth studio setup` | 只运行 `studio/setup.sh`，**期望 venv 已经存在**                                                 |

`setup` 命令不会创建 venv，必须先跑 `install.sh`。

### 解决

运行 `bash install.sh`，由它创建完整的 studio venv。

***

## 2. `install.sh` 报缺少系统依赖

### 现象

```
deps           missing: cmake
               apt-get is not available. Please install with your package manager:
               cmake
```

### 原因

NixOS 没有全局的 `cmake`、`git` 等工具，`install.sh` 用 `command -v cmake` 检测时找不到。

### 解决

在 `flake.nix` 的 `packages` 中添加：

```nix
pkgs.gcc
pkgs.cmake
pkgs.ninja
pkgs.curl.dev    # libcurl 头文件，llama.cpp 编译 HTTPS 支持需要
```

`curl.dev` 是 Nix 的拆包机制——`pkgs.curl` 只有二进制和运行时 `.so`，`pkgs.curl.dev` 提供开发头文件（`curl/curl.h`）和 `.pc` 文件，cmake 的 `find_package(CURL)` 需要这些。

***

## 3. llama.cpp 预编译二进制在 NixOS 上失败

### 现象

```
llama-server: missing=libstdc++.so.6,libssl.so.3,libcrypto.so.3
```

### 原因

NixOS 的 FHS 不标准，预编译的 `llama-server` 二进制按标准 Linux 路径找 `.so`，找不到。

### 解决

`install.sh` 自动 fallback 到源码编译，不需要手动干预。源码编译在 NixOS 上正常工作（因为 dev shell 提供了 cmake、gcc、nvcc）。

***

## 4. flash-attn 安装失败

### 现象

```
warning        No compatible flash-attn prebuilt wheel found
```

源码编译时：

```
RuntimeError: The current installed version of g++ (15.2.0) is greater than
the maximum required version by CUDA 12.9. Please make sure to use an
adequate version of g++ (>=6.0.0, <14.0).
```

### 原因

1. Python 3.13 + PyTorch 2.11 + CUDA 13 没有预编译 wheel
2. 源码编译时，gcc 15.2.0 太新，CUDA 12.9 的 nvcc 最高支持 gcc 14.x

### 解决

暂不安装。flash-attn 不是必须的，没有它训练会用 PyTorch 原生注意力实现（稍慢、显存多用一些）。等社区发布兼容 wheel 后自然解决。

***

## 5. Train / Export 标签灰色不可用（核心问题）

### 现象

Studio Web UI 中 Train 和 Export 标签灰色，无法点击。

### 原因分析（三层问题叠加）

#### 第一层：`torch.cuda.is_available()` 返回 False

Studio 后端 `hardware.py` 中的 `detect_hardware()` 调用 `torch.cuda.is_available()`，返回 False → `CHAT_ONLY = True` → API 返回 `chat_only: true` → 前端禁用 Train/Export。

#### 第二层：nix 的 torch-bin 覆盖了 pip 的 torch

studio venv 的 Python 解释器来自 nix store，`sys.path` 中 nix 的包路径排在 pip 安装的包路径前面：

```
sys.path[3]: /nix/store/...-python3.13-torch-2.11.0/.../site-packages    ← nix 的 torch-bin (CUDA 不可用)
sys.path[26]: /home/mosheng/.unsloth/studio/unsloth_studio/.../site-packages  ← pip 的 torch+cu128 (CUDA 可用)
```

Python 永远加载 nix 的 `torch-bin`，而 `torch-bin` 在 NixOS 上因为缺少 `/dev/nvidia*` 设备节点无法初始化 CUDA（Error 304）。

#### 第三层：`libstdc++.so.6` 和 `libcuda.so` 找不到

即使通过 `PYTHONPATH` 让 pip 的 torch 优先加载，还缺两个动态链接库：

| 缺失库              | 位置                                   | 用途                        |
| ---------------- | ------------------------------------ | ------------------------- |
| `libstdc++.so.6` | `/nix/store/...-gcc-15.2.0-lib/lib/` | C++ 标准库，pip 的 torch 运行时需要 |
| `libcuda.so`     | `/run/opengl-driver/lib/`            | NVIDIA 驱动用户空间库，CUDA 运行时需要 |

NixOS 上这两个库都不在标准 FHS 路径，必须通过 `LD_LIBRARY_PATH` 显式指定。

### 解决

在 `flake.nix` 中做三处修改：

**修改 1**：添加 `gcc.cc.lib` 到 `LD_LIBRARY_PATH`（解决 `libstdc++.so.6`）

```nix
cudaLibPath = pkgs.lib.makeLibraryPath [
  # ... CUDA 库 ...
  pkgs.gcc.cc.lib    # 提供 libstdc++.so.6
];
```

**修改 2**：添加 `/run/opengl-driver/lib` 到 `LD_LIBRARY_PATH`（解决 `libcuda.so`）

```nix
LD_LIBRARY_PATH = "${cudaLibPath}:/run/opengl-driver/lib";
```

**修改 3**：设置 `PYTHONPATH` 让 studio venv 的包优先于 nix store 的包

```bash
_STUDIO_SITE="$HOME/.unsloth/studio/unsloth_studio/lib/python3.13/site-packages"
if [ -d "$_STUDIO_SITE" ]; then
  export PYTHONPATH="$_STUDIO_SITE${PYTHONPATH:+:$PYTHONPATH}"
fi
```

***

## 6. Recipes 内部错误（ncclDevCommCreate 符号未定义）

### 现象

```
ImportError: libtorch_cuda.so: undefined symbol: ncclDevCommCreate
```

### 原因

与 Train/Export 灰色同一个根因——加载了 nix 的 `torch-bin`，其 NCCL 版本与 pip 安装的不一致。

### 解决

同问题 5 的修复，确保加载 pip 的 torch 后自动解决。

***

## 最终 flake.nix 关键配置

```nix
# LD_LIBRARY_PATH 包含：CUDA 库 + gcc 的 libstdc++ + NVIDIA 驱动库
LD_LIBRARY_PATH = "${cudaLibPath}:/run/opengl-driver/lib";

# PYTHONPATH 让 studio venv 的包优先
# （在 postShellHook 中设置）
export PYTHONPATH="$HOME/.unsloth/studio/unsloth_studio/lib/python3.13/site-packages${PYTHONPATH:+:$PYTHONPATH}"

# CMAKE_PREFIX_PATH 让 cmake 找到 libcurl 和 CUDA
CMAKE_PREFIX_PATH = "...:${pkgs.curl.dev}:${pkgs.cudaPackages.cudatoolkit}";
```

***

