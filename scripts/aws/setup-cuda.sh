#!/usr/bin/env bash
# Install the NVIDIA driver and CUDA 13.4 toolkit on the Ubuntu GPU instance.
# HPC SDK 26.11 needs driver 580.65.06 or newer. Does not compile OpenFOAM.
set -euo pipefail

MIN_DRIVER="580.65.06"
KEYRING_URL="https://developer.download.nvidia.com/compute/cuda/repos/ubuntu2404/x86_64/cuda-keyring_1.1-1_all.deb"
TOOLKIT_PKG="cuda-toolkit-13-4"

die() {
  echo "error: $*" >&2
  exit 1
}

if [[ "$(uname -s)" != "Linux" || "$(uname -m)" != "x86_64" ]]; then
  die "setup-cuda.sh runs on the x86_64 Ubuntu GPU instance (this host is $(uname -s) $(uname -m))"
fi
if [[ "$(id -u)" -eq 0 ]]; then
  die "run as the ubuntu user, not root. The script calls sudo."
fi
command -v sudo >/dev/null 2>&1 || die "sudo is not installed"
command -v curl >/dev/null 2>&1 || die "curl is not installed"

export DEBIAN_FRONTEND=noninteractive
export NEEDRESTART_MODE=a

version_ge() {
  # True when $1 >= $2. GNU sort -V is on Ubuntu 24.04.
  printf '%s\n%s\n' "$2" "$1" | sort -C -V
}

driver_version() {
  raw="$(nvidia-smi --query-gpu=driver_version --format=csv,noheader 2>/dev/null || true)"
  raw="${raw%%$'\n'*}"
  printf '%s' "${raw}" | tr -d '[:space:]'
}

driver_ready() {
  command -v nvidia-smi >/dev/null 2>&1 || return 1
  nvidia-smi >/dev/null 2>&1 || return 1
  ver="$(driver_version)"
  [[ -n "${ver}" ]] || return 1
  version_ge "${ver}" "${MIN_DRIVER}"
}

pkg_available() {
  policy="$(apt-cache policy "$1" 2>/dev/null || true)"
  case "${policy}" in
    *'Candidate: (none)'*) return 1 ;;
    *'Candidate:'*) return 0 ;;
    *) return 1 ;;
  esac
}

pkg_installed() {
  status="$(dpkg-query -W -f '${Status}' "$1" 2>/dev/null || true)"
  case "${status}" in
    *'install ok installed'*) return 0 ;;
    *) return 1 ;;
  esac
}

enable_nvidia_repo() {
  keyring_deb="${TMPDIR:-/tmp}/cuda-keyring_1.1-1_all.deb"
  curl -fL --retry 5 --retry-delay 2 -o "${keyring_deb}" "${KEYRING_URL}"
  sudo dpkg -i "${keyring_deb}"
  sudo apt-get update
}

if driver_ready; then
  echo "NVIDIA driver $(driver_version) is already ${MIN_DRIVER} or newer."
else
  echo "Installing kernel headers and an NVIDIA driver at ${MIN_DRIVER} or newer."
  sudo apt-get update
  sudo apt-get install -y --no-install-recommends \
    ca-certificates \
    curl \
    wget \
    gnupg \
    build-essential \
    "linux-headers-$(uname -r)" \
    dkms
  enable_nvidia_repo
  if pkg_available nvidia-driver-pinning-580; then
    sudo apt-get install -y nvidia-driver-pinning-580
  fi
  if pkg_available nvidia-driver-580-open; then
    # Open kernel modules support the T4 (Turing, cc 7.5) from the R560 series on.
    sudo apt-get install -y nvidia-driver-580-open
  elif pkg_available cuda-drivers-580; then
    sudo apt-get install -y cuda-drivers-580
  else
    die "the NVIDIA apt repo has neither nvidia-driver-580-open nor cuda-drivers-580. HPC SDK 26.11 needs driver ${MIN_DRIVER} or newer."
  fi
fi

if ! pkg_installed "${TOOLKIT_PKG}"; then
  if ! pkg_available "${TOOLKIT_PKG}"; then
    sudo apt-get update
    sudo apt-get install -y --no-install-recommends ca-certificates curl
    enable_nvidia_repo
  fi
  if ! pkg_available "${TOOLKIT_PKG}"; then
    die "package ${TOOLKIT_PKG} is not in the NVIDIA apt repo"
  fi
  sudo apt-get install -y "${TOOLKIT_PKG}"
fi

if driver_ready; then
  echo "nvidia-smi:"
  nvidia-smi
  echo "setup-cuda: OK (driver $(driver_version))"
  exit 0
fi

cat >&2 <<EOF
error: the driver packages are installed, but nvidia-smi cannot see the GPU yet.

Reboot, SSH back in, and run this script again:

  sudo reboot
  ./scripts/aws/setup-cuda.sh

HPC SDK 26.11 needs driver ${MIN_DRIVER} or newer. A successful nvidia-smi is required before build-openfoam.sh.
EOF
exit 1
