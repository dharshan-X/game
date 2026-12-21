#!/usr/bin/env bash
set -euo pipefail

GODOT_VERSION="${GODOT_VERSION:-4.8-stable}"
GODOT_DIR="${HOME}/.local/opt/godot-${GODOT_VERSION}"
GODOT_BIN="${GODOT_DIR}/Godot_v${GODOT_VERSION}_linux.x86_64"

# Ensure non-interactive shells load ~/.bashrc exports (e.g., BASH_ENV)
if [ -f "${HOME}/.bashrc" ]; then
  sed -i '/case \$- in/,/esac/d' "${HOME}/.bashrc" 2>/dev/null || true
fi

# System packages required for Godot headless/software Vulkan and the asset pipeline.
# Note: python3-numpy and python3-pil target Ubuntu's system Python used by Blender's glTF exporter.
REQUIRED_PACKAGES=(
  mesa-vulkan-drivers
  blender
  imagemagick
  ffmpeg
  python3-numpy
  python3-pil
  libgl1
  libglu1-mesa
  libvulkan1
  libfontconfig1
  libasound2t64
  libxcursor1
  libxinerama1
  libxrandr2
  libxi6
  libxkbcommon0
  libwayland-client0
  libdbus-1-3
  unzip
  curl
)

MISSING_PACKAGES=()
for pkg in "${REQUIRED_PACKAGES[@]}"; do
  if ! dpkg-query -W -f='${Status}' "${pkg}" 2>/dev/null | grep -q '^install ok installed$'; then
    MISSING_PACKAGES+=("${pkg}")
  fi
done

if [ "${#MISSING_PACKAGES[@]}" -gt 0 ]; then
  export DEBIAN_FRONTEND=noninteractive
  sudo apt-get update -qq
  sudo apt-get install -y --no-install-recommends "${MISSING_PACKAGES[@]}"
fi

# Install Godot 4.8-stable under ~/.local/opt (no root required)
mkdir -p "${GODOT_DIR}" "${HOME}/.local/bin"
if [ ! -x "${GODOT_BIN}" ]; then
  TMP_ZIP="$(mktemp --suffix=.zip)"
  trap 'rm -f "${TMP_ZIP}"' EXIT
  curl -fSL "https://github.com/godotengine/godot/releases/download/${GODOT_VERSION}/Godot_v${GODOT_VERSION}_linux.x86_64.zip" -o "${TMP_ZIP}"
  unzip -qo "${TMP_ZIP}" -d "${GODOT_DIR}"
  rm -f "${TMP_ZIP}"
  trap - EXIT
  chmod +x "${GODOT_BIN}"
fi

ln -sfn "${GODOT_BIN}" "${HOME}/.local/bin/godot"
ln -sfn "${GODOT_BIN}" "${HOME}/.local/bin/godot4"

if [ -f "${HOME}/.bashrc" ]; then
  grep -qxF 'export PATH="$HOME/.local/bin:$PATH"' "${HOME}/.bashrc" || echo 'export PATH="$HOME/.local/bin:$PATH"' >> "${HOME}/.bashrc"
fi
export PATH="${HOME}/.local/bin:${PATH}"

# Install GDScript lint/format tools and Python image/heightmap libraries
PYTHON_DEPS=("gdtoolkit==4.8.0" "pillow" "numpy" "scipy")
if ! python3 -c "import gdtoolkit, PIL, numpy, scipy; from importlib.metadata import version; assert version('gdtoolkit') == '4.8.0'" >/dev/null 2>&1; then
  if python3 -c "import sysconfig, pathlib; p = pathlib.Path(sysconfig.get_path('stdlib')) / 'EXTERNALLY-MANAGED'; raise SystemExit(0 if p.exists() else 1)" 2>/dev/null; then
    python3 -m pip install --break-system-packages --no-input -q "${PYTHON_DEPS[@]}"
  else
    python3 -m pip install --no-input -q "${PYTHON_DEPS[@]}"
  fi
fi

echo "Godot ${GODOT_VERSION} environment ready."
