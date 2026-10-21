#!/usr/bin/env bash
set -e

SCRIPT_DIR="$( cd "$( dirname "${BASH_SOURCE[0]}" )" && pwd )"
cd "$SCRIPT_DIR"

# Target files: allow passing specific files (e.g. ./build.sh cv_en.tex)
TARGET_FILES=("$@")
if [ ${#TARGET_FILES[@]} -eq 0 ]; then
  TARGET_FILES=("cv_en.tex" "cv_pt.tex")
fi

# Detect container tool: allow manual override via CONTAINER_TOOL,
# otherwise check for docker, podman, nerdctl, or finch.
CONTAINER_TOOLS=("docker" "podman" "nerdctl" "finch")

is_available() {
  local cmd="$1"
  local bin_path
  bin_path="$(type -P "$cmd" 2>/dev/null)" || return 1
  [ -n "$bin_path" ] && [ -x "$bin_path" ]
}

if [ -n "${CONTAINER_TOOL:-}" ]; then
  if ! is_available "$CONTAINER_TOOL"; then
    echo "Error: Specified CONTAINER_TOOL='$CONTAINER_TOOL' is not installed or not executable in PATH." >&2
    exit 1
  fi
else
  for tool in "${CONTAINER_TOOLS[@]}"; do
    if is_available "$tool"; then
      CONTAINER_TOOL="$tool"
      break
    fi
  done
fi

if [ -z "${CONTAINER_TOOL:-}" ]; then
  echo "Error: No supported container tool found." >&2
  echo "Please install one of: ${CONTAINER_TOOLS[*]} (or set CONTAINER_TOOL)." >&2
  exit 1
fi

echo "==> Using container tool: $CONTAINER_TOOL ($("$CONTAINER_TOOL" --version 2>/dev/null | head -n1 || echo "version unknown"))"

# Set volume mount and container image
VOLUME_MOUNT="$(pwd):/data"
IMAGE_NAME="${CONTAINER_IMAGE:-texlive/texlive}"

# For Podman (especially on SELinux systems), use :Z on volume mounts
# and use fully qualified registry image name to avoid interactive short-name prompts.
if [ "$CONTAINER_TOOL" = "podman" ]; then
  VOLUME_MOUNT="$(pwd):/data:Z"
  if [[ "$IMAGE_NAME" != *"."*/* ]]; then
    IMAGE_NAME="docker.io/$IMAGE_NAME"
  fi
fi

image_exists() {
  local tool="$1"
  local image="$2"
  if [ "$tool" = "podman" ]; then
    podman image exists "$image" 2>/dev/null
  else
    "$tool" image inspect "$image" >/dev/null 2>&1
  fi
}

# Check if the container image is available locally, pull with visible progress if missing
if ! image_exists "$CONTAINER_TOOL" "$IMAGE_NAME"; then
  echo "==> Container image '$IMAGE_NAME' not found locally."
  echo "==> Pulling image... (TeX Live image is ~5.9 GB; this may take several minutes on first run)"
  "$CONTAINER_TOOL" pull "$IMAGE_NAME"
else
  echo "==> Container image '$IMAGE_NAME' is present."
fi

# Compile each target file
for tex_file in "${TARGET_FILES[@]}"; do
  if [ ! -f "$tex_file" ]; then
    echo "Error: Source file '$tex_file' not found." >&2
    exit 1
  fi

  echo "==> Compiling $tex_file with XeLaTeX..."
  if ! "$CONTAINER_TOOL" run --rm -v "$VOLUME_MOUNT" -w /data "$IMAGE_NAME" \
    xelatex -interaction=nonstopmode -halt-on-error "$tex_file"; then
    echo "" >&2
    echo "Error: Compilation failed for $tex_file!" >&2
    log_file="${tex_file%.tex}.log"
    if [ -f "$log_file" ]; then
      echo "=== Error details from $log_file ===" >&2
      grep -A 4 -E "^\!" "$log_file" 2>/dev/null | head -n 30 >&2 || true
      echo "=====================================" >&2
      echo "Check full log at: $log_file" >&2
    fi
    exit 1
  fi
done

echo ""
echo "==> Done. Generated PDF files:"
for tex_file in "${TARGET_FILES[@]}"; do
  pdf_file="${tex_file%.tex}.pdf"
  if [ -f "$pdf_file" ]; then
    ls -lh "$pdf_file"
  fi
done