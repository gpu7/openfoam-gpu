#!/usr/bin/env bash
# Clone OpenFOAM v2612 and build it with nvc++ -stdpar on the GPU instance.
# Tries tag OpenFOAM-v2612, then branch OpenFOAM-v2612-rc.
# Patches the clone only. Nothing from the clone is committed to this repo.
set -euo pipefail

FOAM_GIT_URL="${FOAM_GIT_URL:-https://gitlab.com/openfoam/core/openfoam.git}"
FOAM_DIR="${FOAM_DIR:-${HOME}/OpenFOAM/OpenFOAM-v2612}"
NVCOMPILERS="${NVCOMPILERS:-/opt/nvidia/hpc_sdk}"
NVHPC_VERSION="${NVHPC_VERSION:-26.11}"
NVHPC_TARBALL_URL="https://developer.download.nvidia.com/hpc-sdk/26.11/nvhpc_2026_2611_Linux_x86_64_cuda_13.4.tar.gz"
NVHPC_TARBALL_NAME="nvhpc_2026_2611_Linux_x86_64_cuda_13.4.tar.gz"
WM_NCOMPPROCS="${WM_NCOMPPROCS:-2}"

die() {
  echo "error: $*" >&2
  exit 1
}

if [[ "$(uname -s)" != "Linux" || "$(uname -m)" != "x86_64" ]]; then
  die "build-openfoam.sh runs on the x86_64 Ubuntu GPU instance (this host is $(uname -s) $(uname -m))"
fi
if [[ "$(id -u)" -eq 0 ]]; then
  die "run as the ubuntu user, not root. The script calls sudo."
fi
command -v sudo >/dev/null 2>&1 || die "sudo is not installed"
command -v nvidia-smi >/dev/null 2>&1 || die "nvidia-smi is not on PATH. Run ./scripts/aws/setup-cuda.sh first."
nvidia-smi >/dev/null 2>&1 || die "nvidia-smi cannot see the GPU. Reboot and run ./scripts/aws/setup-cuda.sh again."

export DEBIAN_FRONTEND=noninteractive
export NEEDRESTART_MODE=a

case "${WM_NCOMPPROCS}" in
  ''|*[!0-9]*) die "WM_NCOMPPROCS must be a positive integer" ;;
esac
if [[ "${WM_NCOMPPROCS}" -lt 1 ]]; then
  die "WM_NCOMPPROCS must be at least 1"
fi

if [[ -z "${FOAM_GPU_CC:-}" ]]; then
  cap="$(nvidia-smi --query-gpu=compute_cap --format=csv,noheader 2>/dev/null || true)"
  cap="${cap%%$'\n'*}"
  cap="$(printf '%s' "${cap}" | tr -d '[:space:].')"
  case "${cap}" in
    [0-9][0-9]|[0-9][0-9][0-9]) FOAM_GPU_CC="${cap}" ;;
    *)
      echo "warning: could not read compute capability; using 75 (T4 / g4dn)" >&2
      FOAM_GPU_CC="75"
      ;;
  esac
fi
case "${FOAM_GPU_CC}" in
  [0-9][0-9]|[0-9][0-9][0-9]) ;;
  *) die "FOAM_GPU_CC must be a compute capability without a dot, such as 75" ;;
esac

# mem:unified needs HMM, which is Ampere (cc 8.0) and later. T4 is Turing.
if [[ -z "${FOAM_GPU_MEM:-}" ]]; then
  if [[ "${FOAM_GPU_CC}" -lt 80 ]]; then
    FOAM_GPU_MEM="mem:managed"
  else
    FOAM_GPU_MEM="mem:unified,managed"
  fi
fi
case "${FOAM_GPU_MEM}" in
  mem:[A-Za-z0-9:,._-]*) ;;
  *) die "FOAM_GPU_MEM must look like mem:managed or mem:unified,managed" ;;
esac

echo "OpenFOAM GPU target: cc${FOAM_GPU_CC},${FOAM_GPU_MEM}"

sudo apt-get update
sudo apt-get install -y --no-install-recommends \
  build-essential \
  gfortran \
  ca-certificates \
  curl \
  git \
  flex \
  bison \
  cmake \
  zlib1g-dev \
  libfftw3-dev \
  libopenmpi-dev \
  openmpi-bin \
  libscotch-dev \
  libptscotch-dev \
  python3 \
  tmux

nvarch="$(uname -s)_$(uname -m)"
nvc_bin="${NVCOMPILERS}/${nvarch}/${NVHPC_VERSION}/compilers/bin"

prepend_path() {
  case "$1" in
    PATH)
      case ":${PATH:-}:" in
        *":$2:"*) ;;
        *) PATH="$2${PATH:+:$PATH}"; export PATH ;;
      esac
      ;;
    MANPATH)
      case ":${MANPATH:-}:" in
        *":$2:"*) ;;
        *) MANPATH="$2${MANPATH:+:$MANPATH}"; export MANPATH ;;
      esac
      ;;
    LD_LIBRARY_PATH)
      case ":${LD_LIBRARY_PATH:-}:" in
        *":$2:"*) ;;
        *) LD_LIBRARY_PATH="$2${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}"; export LD_LIBRARY_PATH ;;
      esac
      ;;
    *)
      die "prepend_path does not know $1"
      ;;
  esac
}

load_nvhpc() {
  [[ -x "${nvc_bin}/nvc++" ]] || die "nvc++ is not at ${nvc_bin}/nvc++"
  export NVARCH="${nvarch}"
  export NVCOMPILERS
  prepend_path PATH "${nvc_bin}"
  man_dir="${NVCOMPILERS}/${nvarch}/${NVHPC_VERSION}/compilers/man"
  if [[ -d "${man_dir}" ]]; then
    prepend_path MANPATH "${man_dir}"
  fi
  comp_lib="${NVCOMPILERS}/${nvarch}/${NVHPC_VERSION}/compilers/lib"
  if [[ -d "${comp_lib}" ]]; then
    prepend_path LD_LIBRARY_PATH "${comp_lib}"
  fi
  cuda_lib="${NVCOMPILERS}/${nvarch}/${NVHPC_VERSION}/cuda/13.4/lib64"
  if [[ -d "${cuda_lib}" ]]; then
    prepend_path LD_LIBRARY_PATH "${cuda_lib}"
  fi
  math_lib="${NVCOMPILERS}/${nvarch}/${NVHPC_VERSION}/math_libs/13.4/lib64"
  if [[ -d "${math_lib}" ]]; then
    prepend_path LD_LIBRARY_PATH "${math_lib}"
  fi
}

install_nvhpc() {
  if [[ -x "${nvc_bin}/nvc++" ]]; then
    echo "nvc++ already installed at ${nvc_bin}"
    return 0
  fi
  cache="${HOME}/.cache/openfoam-gpu"
  mkdir -p "${cache}"
  avail_kb="$(df -Pk "${HOME}" | awk 'NR==2 { print $4 }')"
  if [[ "${avail_kb}" -lt 20000000 ]]; then
    die "need at least 20 GB free under ${HOME} for the HPC SDK tarball"
  fi
  tarball="${cache}/${NVHPC_TARBALL_NAME}"
  if [[ ! -f "${tarball}" ]]; then
    echo "downloading HPC SDK ${NVHPC_VERSION} (about 7.5 GB)"
    curl -fL --retry 5 --retry-delay 5 -C - \
      -o "${tarball}.partial" \
      "${NVHPC_TARBALL_URL}"
    mv "${tarball}.partial" "${tarball}"
  fi
  size="$(wc -c <"${tarball}" | tr -d '[:space:]')"
  if [[ "${size}" -lt 1000000000 ]]; then
    die "HPC SDK tarball looks truncated (${size} bytes): ${tarball}"
  fi
  if [[ ! -x "${cache}/nvhpc_2026_2611_Linux_x86_64_cuda_13.4/install" ]]; then
    tar -C "${cache}" -xzf "${tarball}"
  fi
  installer="${cache}/nvhpc_2026_2611_Linux_x86_64_cuda_13.4/install"
  [[ -x "${installer}" ]] || die "HPC SDK install script not found at ${installer}"
  echo "installing HPC SDK ${NVHPC_VERSION} under ${NVCOMPILERS}"
  (
    cd "${cache}/nvhpc_2026_2611_Linux_x86_64_cuda_13.4"
    sudo env \
      NVHPC_SILENT=true \
      NVHPC_INSTALL_DIR="${NVCOMPILERS}" \
      NVHPC_INSTALL_TYPE=single \
      NVHPC_DEFAULT_CUDA=13.4 \
      NVHPC_STDPAR_CUDACC="${FOAM_GPU_CC}" \
      ./install
  )
  [[ -x "${nvc_bin}/nvc++" ]] || die "silent HPC SDK install finished without ${nvc_bin}/nvc++"
}

install_nvhpc
load_nvhpc
nvc++ --version

mem_gib="$(awk '/MemAvailable:/ { printf "%d", $2/1024/1024 }' /proc/meminfo)"
if [[ "${mem_gib}" -lt 20 ]]; then
  swap_show="$(swapon --show || true)"
  case "${swap_show}" in
    *'/swapfile'*) ;;
    *)
      echo "MemAvailable is ${mem_gib} GiB. Adding a 16 GiB swap file for Allwmake."
      sudo fallocate -l 16G /swapfile
      sudo chmod 600 /swapfile
      sudo mkswap /swapfile
      sudo swapon /swapfile
      ;;
  esac
  if ! grep -q '^/swapfile ' /etc/fstab; then
    echo '/swapfile none swap sw 0 0' | sudo tee -a /etc/fstab >/dev/null
  fi
fi

mkdir -p "$(dirname "${FOAM_DIR}")"
if [[ ! -d "${FOAM_DIR}/.git" ]]; then
  git clone "${FOAM_GIT_URL}" "${FOAM_DIR}"
fi
git -C "${FOAM_DIR}" fetch --tags --prune origin

if git -C "${FOAM_DIR}" rev-parse --verify --quiet refs/tags/OpenFOAM-v2612 >/dev/null; then
  foam_ref="refs/tags/OpenFOAM-v2612"
  foam_label="OpenFOAM-v2612"
elif git -C "${FOAM_DIR}" rev-parse --verify --quiet refs/remotes/origin/OpenFOAM-v2612-rc >/dev/null; then
  foam_ref="origin/OpenFOAM-v2612-rc"
  foam_label="OpenFOAM-v2612-rc"
else
  die "neither tag OpenFOAM-v2612 nor branch OpenFOAM-v2612-rc is in ${FOAM_DIR}"
fi
echo "OpenFOAM ref: ${foam_label}"

target="$(git -C "${FOAM_DIR}" rev-parse "${foam_ref}^{commit}")"
head="$(git -C "${FOAM_DIR}" rev-parse HEAD)"
if [[ "${head}" != "${target}" ]]; then
  if [[ -n "$(git -C "${FOAM_DIR}" status --porcelain)" ]]; then
    git -C "${FOAM_DIR}" status --short >&2
    die "${FOAM_DIR} has local changes and is not ${foam_label}. Move it aside or clean it, then rerun."
  fi
  git -C "${FOAM_DIR}" checkout --detach "${target}"
fi

replace_assignment() {
  file="$1"
  var="$2"
  value="$3"
  [[ -f "${file}" ]] || die "missing ${file}"
  if grep -q "^${var}=${value}$" "${file}"; then
    return 0
  fi
  if ! grep -q "^${var}=" "${file}"; then
    die "${file} has no ${var}= line to retarget"
  fi
  sed -i -E "s|^${var}=.*|${var}=${value}|" "${file}"
  grep -q "^${var}=${value}$" "${file}" || die "failed to set ${var} in ${file}"
}

# System Scotch and FFTW. Do not compile ThirdParty.
replace_assignment \
  "${FOAM_DIR}/etc/config.sh/scotch" \
  SCOTCH_VERSION \
  scotch-system
replace_assignment \
  "${FOAM_DIR}/etc/config.sh/FFTW" \
  fftw_version \
  fftw-system
sed -i -E 's|^export SCOTCH_ARCH_PATH=.*|export SCOTCH_ARCH_PATH=/usr|' \
  "${FOAM_DIR}/etc/config.sh/scotch"
sed -i -E 's|^export FFTW_ARCH_PATH=.*|export FFTW_ARCH_PATH=/usr|' \
  "${FOAM_DIR}/etc/config.sh/FFTW"
grep -q '^export SCOTCH_ARCH_PATH=/usr$' "${FOAM_DIR}/etc/config.sh/scotch" \
  || die "failed to point SCOTCH_ARCH_PATH at /usr"
grep -q '^export FFTW_ARCH_PATH=/usr$' "${FOAM_DIR}/etc/config.sh/FFTW" \
  || die "failed to point FFTW_ARCH_PATH at /usr"

rules="${FOAM_DIR}/wmake/rules/linux64Nvidia-gpu/c++"
[[ -f "${rules}" ]] || die "missing ${rules}"
gpu_spec="cc${FOAM_GPU_CC},${FOAM_GPU_MEM}"
if grep -F -q -- "-gpu=${gpu_spec}" "${rules}"; then
  echo "GPU flags already target ${gpu_spec}"
elif grep -F -q -- "-gpu=cc" "${rules}"; then
  sed -i -E "s/-gpu=cc[0-9]+,mem:[A-Za-z0-9:,._-]+/-gpu=${gpu_spec}/" "${rules}"
else
  die "${rules} has no -gpu=cc flag. Refusing to guess a new compile line."
fi
grep -F -q -- "-gpu=${gpu_spec}" "${rules}" || die "failed to set -gpu=${gpu_spec}"
echo "GPU flags: -gpu=${gpu_spec}"

cat >"${FOAM_DIR}/etc/prefs.sh" <<EOF
# Written by scripts/aws/build-openfoam.sh. This file stays in the clone.
export WM_COMPILER=Nvidia-gpu
export WM_COMPILER_TYPE=system
export WM_MPLIB=SYSTEMOPENMPI
export WM_BUILD_TAG=-cc${FOAM_GPU_CC}
EOF

(
  cd "${FOAM_DIR}"
  set +u
  # shellcheck disable=SC1091
  . etc/bashrc \
    WM_COMPILER=Nvidia-gpu \
    WM_COMPILER_TYPE=system \
    WM_MPLIB=SYSTEMOPENMPI \
    "WM_BUILD_TAG=-cc${FOAM_GPU_CC}"
  set -u
  load_nvhpc
  if [[ "${WM_COMPILER:-}" != "Nvidia-gpu" ]]; then
    die "WM_COMPILER is '${WM_COMPILER:-unset}' after sourcing etc/bashrc"
  fi
  command -v nvc++ >/dev/null 2>&1 || die "nvc++ left PATH after sourcing etc/bashrc"
  echo "WM_OPTIONS=${WM_OPTIONS:-}"
  echo "WM_MPLIB=${WM_MPLIB:-}"
  wmake -show-cxx || true
  export WM_NCOMPPROCS
  echo "Starting Allwmake -j ${WM_NCOMPPROCS}. A full nvc++ -stdpar build on 4 vCPU takes several hours."
  echo "Run this script inside tmux if the SSH session can drop."
  ./Allwmake -j "${WM_NCOMPPROCS}" -s
)

echo "build-openfoam: OK (${foam_label}, -gpu=${gpu_spec})"
