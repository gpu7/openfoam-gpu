#!/usr/bin/env bash
# Run a copy of cases/cavity with icoFoam and report whether the GPU was used.
# The tracked case is not modified. The copy uses aDIC and a 64x64 mesh.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
CASE_SRC="${ROOT}/cases/cavity"
FOAM_DIR="${FOAM_DIR:-${HOME}/OpenFOAM/OpenFOAM-v2612}"
NVCOMPILERS="${NVCOMPILERS:-/opt/nvidia/hpc_sdk}"
NVHPC_VERSION="${NVHPC_VERSION:-26.11}"

die() {
  echo "error: $*" >&2
  exit 1
}

if [[ "$(uname -s)" != "Linux" || "$(uname -m)" != "x86_64" ]]; then
  die "smoke-test-gpu.sh runs on the x86_64 Ubuntu GPU instance (this host is $(uname -s) $(uname -m))"
fi
[[ -d "${CASE_SRC}" ]] || die "missing case ${CASE_SRC}"
[[ -f "${FOAM_DIR}/etc/bashrc" ]] || die "missing ${FOAM_DIR}/etc/bashrc. Run ./scripts/aws/build-openfoam.sh first."
command -v nvidia-smi >/dev/null 2>&1 || die "nvidia-smi is not on PATH"
nvidia-smi >/dev/null 2>&1 || die "nvidia-smi cannot see the GPU"

if [[ -z "${FOAM_GPU_CC:-}" ]]; then
  cap="$(nvidia-smi --query-gpu=compute_cap --format=csv,noheader 2>/dev/null || true)"
  cap="${cap%%$'\n'*}"
  cap="$(printf '%s' "${cap}" | tr -d '[:space:].')"
  case "${cap}" in
    [0-9][0-9]|[0-9][0-9][0-9]) FOAM_GPU_CC="${cap}" ;;
    *) FOAM_GPU_CC="75" ;;
  esac
fi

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
  if [[ ! -x "${nvc_bin}/nvc++" ]]; then
    return 0
  fi
  export NVARCH="${nvarch}"
  export NVCOMPILERS
  prepend_path PATH "${nvc_bin}"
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

workdir="$(mktemp -d "${TMPDIR:-/tmp}/openfoam-gpu-smoke.XXXXXX")"
cleanup() {
  rm -rf "${workdir}"
}
trap cleanup EXIT

cp -R "${CASE_SRC}/." "${workdir}/"

mesh="${workdir}/system/blockMeshDict"
solvers="${workdir}/system/fvSolution"
grep -F -q '(16 16 1)' "${mesh}" || die "blockMeshDict has no (16 16 1) cell count to raise"
sed -i -E 's/\(16 16 1\)/(64 64 1)/' "${mesh}"
grep -F -q '(64 64 1)' "${mesh}" || die "failed to set the smoke mesh to 64x64"
grep -F -q 'preconditioner  DIC;' "${solvers}" || die "fvSolution has no DIC preconditioner to switch"
sed -i 's/preconditioner  DIC;/preconditioner  aDIC;/' "${solvers}"
grep -F -q 'preconditioner  aDIC;' "${solvers}" || die "failed to set the smoke preconditioner to aDIC"
grep -F -q '(16 16 1)' "${CASE_SRC}/system/blockMeshDict" || die "tracked blockMeshDict changed; smoke test must edit only the copy"
grep -F -q 'preconditioner  DIC;' "${CASE_SRC}/system/fvSolution" || die "tracked fvSolution changed; smoke test must edit only the copy"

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
  command -v blockMesh >/dev/null 2>&1 || die "blockMesh is not on PATH. Run ./scripts/aws/build-openfoam.sh first."
  command -v icoFoam >/dev/null 2>&1 || die "icoFoam is not on PATH. Run ./scripts/aws/build-openfoam.sh first."

  cd "${workdir}"
  blockMesh >"${workdir}/log.blockMesh" 2>&1

  baseline="$(nvidia-smi --query-gpu=memory.used --format=csv,noheader,nounits 2>/dev/null || true)"
  baseline="${baseline%%$'\n'*}"
  baseline="$(printf '%s' "${baseline}" | tr -d '[:space:]')"
  case "${baseline}" in
    ''|*[!0-9]*) baseline=0 ;;
  esac

  nvidia-smi \
    --query-gpu=memory.used,utilization.gpu \
    --format=csv,noheader,nounits \
    -lms 20 >"${workdir}/nvidia-gpu.csv" 2>/dev/null &
  gpu_pid=$!
  nvidia-smi \
    --query-compute-apps=pid,process_name,used_gpu_memory \
    --format=csv,noheader \
    -lms 20 >"${workdir}/nvidia-apps.csv" 2>/dev/null &
  apps_pid=$!

  set +e
  icoFoam >"${workdir}/log.icoFoam" 2>&1
  foam_rc=$?
  set -e

  kill "${gpu_pid}" "${apps_pid}" 2>/dev/null || true
  wait "${gpu_pid}" 2>/dev/null || true
  wait "${apps_pid}" 2>/dev/null || true

  if [[ "${foam_rc}" -ne 0 ]] || ! grep -q '^End$' "${workdir}/log.icoFoam"; then
    echo "error: icoFoam did not finish (exit ${foam_rc})" >&2
    tail -n 40 "${workdir}/log.icoFoam" >&2 || true
    exit 1
  fi

  if [[ ! -s "${workdir}/nvidia-gpu.csv" && ! -s "${workdir}/nvidia-apps.csv" ]]; then
    echo "warning: nvidia-smi produced no samples during icoFoam" >&2
  fi

  peak="${baseline}"
  if [[ -f "${workdir}/nvidia-gpu.csv" ]]; then
    while IFS= read -r line; do
      used="${line%%,*}"
      used="$(printf '%s' "${used}" | tr -d '[:space:]')"
      case "${used}" in
        ''|*[!0-9]*) continue ;;
      esac
      if [[ "${used}" -gt "${peak}" ]]; then
        peak="${used}"
      fi
    done <"${workdir}/nvidia-gpu.csv"
  fi

  gpu_used=0
  if [[ -f "${workdir}/nvidia-apps.csv" ]] && grep -E -q '^[0-9]+,[[:space:]]*[^,[:space:]]' "${workdir}/nvidia-apps.csv"; then
    gpu_used=1
  fi
  if [[ "${peak}" -ge $((baseline + 64)) ]]; then
    gpu_used=1
  fi

  echo "nvidia-smi: baseline ${baseline} MiB, peak ${peak} MiB"
  if [[ "${gpu_used}" -eq 1 ]]; then
    echo "GPU: used"
  else
    echo "GPU: not used"
    exit 1
  fi
)
