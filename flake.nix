{
  description = "A Nix-flake-based Python development environment";

  inputs.nixpkgs.url = "https://flakehub.com/f/NixOS/nixpkgs/0.1"; # unstable Nixpkgs

  outputs =
    { self, ... }@inputs:

    let
      supportedSystems = [
        "x86_64-linux"
        "aarch64-linux"
        "x86_64-darwin"
        "aarch64-darwin"
      ];
      forEachSupportedSystem =
        f:
        inputs.nixpkgs.lib.genAttrs supportedSystems (
          system:
          f {
            inherit system;
            pkgs = import inputs.nixpkgs {
              inherit system;
              config = {
                allowUnfree = true;
                cudaSupport = true;
              };
              overlays = [
                (final: prev: {
                  pythonPackagesExtensions = prev.pythonPackagesExtensions ++ [
                    (python-final: python-prev: {
                      cuda-bindings = python-prev.cuda-bindings.overridePythonAttrs (old: {
                        version = "12.9.5";
                        src = final.fetchFromGitHub {
                          owner = "NVIDIA";
                          repo = "cuda-python";
                          tag = "v12.9.5";
                          hash = "sha256-wdjytQiO3WaTGAa8balMThS87XCpdjbzQgG0QwkJbKE=";
                        };
                      });
                    })
                  ];
                  cudaPackages = prev.cudaPackages.overrideScope (
                    cuda-final: cuda-prev: {
                      nccl = cuda-prev.nccl.overrideAttrs (old: {
                        NVCC_GENCODE = "-gencode=arch=compute_86,code=sm_86";
                      });
                    }
                  );
                })
              ];
            };
          }
        );

      /*
        Change this value ({major}.{min}) to
        update the Python virtual-environment
        version. When you do this, make sure
        to delete the `.venv` directory to
        have the hook rebuild it for the new
        version, since it won't overwrite an
        existing one. After this, reload the
        development shell to rebuild it.
        You'll see a warning asking you to
        do this when version mismatches are
        present. For safety, removal should
        be a manual step, even if trivial.
      */
      version = "3.13";
    in
    {
      devShells = forEachSupportedSystem (
        { pkgs, system }:
        let
          concatMajorMinor =
            v:
            pkgs.lib.pipe v [
              pkgs.lib.versions.splitVersion
              (pkgs.lib.sublist 0 2)
              pkgs.lib.concatStrings
            ];

          python = pkgs."python${concatMajorMinor version}";

          cudaLibPath = pkgs.lib.makeLibraryPath [
            pkgs.cudaPackages.cudatoolkit
            pkgs.cudaPackages.cudnn
            pkgs.cudaPackages.nccl
            pkgs.cudaPackages.libcublas
            pkgs.cudaPackages.libcurand
            pkgs.cudaPackages.libcusparse
            pkgs.cudaPackages.cuda_nvrtc
            pkgs.cudaPackages.libnvjitlink
            pkgs.gcc.cc.lib
            pkgs.ffmpeg
          ];
        in
        {
          default = pkgs.mkShellNoCC {
            venvDir = ".venv";

            CUDA_PATH = "${pkgs.cudaPackages.cudatoolkit}";
            CUDAHOSTCXX = "${pkgs.gcc13}/bin/g++";
            LD_LIBRARY_PATH = "${cudaLibPath}:/run/opengl-driver/lib";
            CMAKE_PREFIX_PATH = pkgs.lib.concatStringsSep ":" [
              "${pkgs.curl.dev}"
              "${pkgs.cudaPackages.cudatoolkit}"
            ];
            UV_INDEX_URL = "https://pypi.tuna.tsinghua.edu.cn/simple";
            UV_EXTRA_INDEX_URL = "https://pypi.org/simple";

            postShellHook = ''
              venvVersionWarn() {
              	local venvVersion
              	venvVersion="$("$venvDir/bin/python" -c 'import platform; print(platform.python_version())')"

              	[[ "$venvVersion" == "${python.version}" ]] && return

              	cat <<EOF
              Warning: Python version mismatch: [$venvVersion (venv)] != [${python.version}]
                       Delete '$venvDir' and reload to rebuild for version ${python.version}
              EOF
              }

              venvVersionWarn

              if [ -f "$venvDir/pyvenv.cfg" ]; then
              	sed -i 's/include-system-site-packages = false/include-system-site-packages = true/' "$venvDir/pyvenv.cfg"
              fi

              if [ ! -f "$venvDir/bin/unsloth" ]; then
              	echo "Installing unsloth via uv..."
              	uv pip install "unsloth"
              fi

              if [ ! -x "$HOME/.unsloth/studio/unsloth_studio/bin/python" ]; then
              	echo ""
              	echo "⚠  Unsloth Studio is not set up yet."
              	echo "   Run:  bash install.sh"
              	echo ""
                curl -fsSL https://unsloth.ai/install.sh | bash
              fi

              if [ -f "$HOME/.unsloth/studio/unsloth_studio/pyvenv.cfg" ]; then
              	sed -i 's/include-system-site-packages = true/include-system-site-packages = false/' "$HOME/.unsloth/studio/unsloth_studio/pyvenv.cfg"
              fi

              _STUDIO_SITE="$HOME/.unsloth/studio/unsloth_studio/lib/python3.13/site-packages"
              if [ -d "$_STUDIO_SITE" ]; then
              	export PYTHONPATH="$_STUDIO_SITE''${PYTHONPATH:+:$PYTHONPATH}"
              fi
            '';

            packages =
              (with python.pkgs; [
                venvShellHook
                uv
                torch-bin
              ])
              ++ [
                self.formatter.${system}
                pkgs.cudaPackages.cudatoolkit
                pkgs.cudaPackages.cudnn
                pkgs.cudaPackages.nccl
                pkgs.cudaPackages.libcublas
                pkgs.cudaPackages.libcurand
                pkgs.cudaPackages.libcusparse
                pkgs.cudaPackages.cuda_nvrtc
                pkgs.cudaPackages.libnvjitlink
                pkgs.gcc
                pkgs.gcc13
                pkgs.cmake
                pkgs.ninja
                pkgs.bashInteractive
                pkgs.git
                pkgs.curl
                pkgs.curl.dev
                pkgs.pciutils
                pkgs.ffmpeg
                pkgs.gh
              ];
          };
        }
      );

      formatter = forEachSupportedSystem ({ pkgs, ... }: pkgs.nixfmt);
    };
}
