#!/usr/bin/env bash
# Build the local CPU image and run the cavity case.
# Copies the case to a temp directory so cases/cavity stays clean.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
IMAGE="${OPENFOAM_IMAGE:-opencfd/openfoam-dev:2612}"
LOCAL_TAG="${LOCAL_TAG:-openfoam-gpu:local}"
CASE_SRC="${ROOT}/cases/cavity"

if ! command -v docker >/dev/null 2>&1; then
  echo "error: docker is not installed or not on PATH" >&2
  exit 1
fi

if ! docker info >/dev/null 2>&1; then
  echo "error: the Docker daemon is not running" >&2
  exit 1
fi

platform=""
machine="$(uname -m)"
case "${machine}" in
  arm64|aarch64) platform="linux/arm64" ;;
esac

# A missing manifest is an upstream gap, not a reason to pull an older tag.
if ! docker manifest inspect "${IMAGE}" >/dev/null 2>&1; then
  cat >&2 <<EOF
error: official image ${IMAGE} is not available.

OpenFOAM v2612 was announced on 2026-12-16. On 2026-12-17 Docker Hub had
no opencfd/openfoam-dev:2612 tag (newest dev tag was 2512, and that tag
publishes linux/arm64). Distro packages and apptainer images were listed
as coming in January 2027.

This script does not fall back to an older image.
To point at another image on purpose:

  OPENFOAM_IMAGE=opencfd/openfoam-dev:2512 ./scripts/smoke-test.sh

2512 is an older OpenFOAM release.
EOF
  exit 1
fi

workdir="$(mktemp -d "${TMPDIR:-/tmp}/openfoam-gpu-smoke.XXXXXX")"
cleanup() {
  rm -rf "${workdir}"
}
trap cleanup EXIT

cp -R "${CASE_SRC}/." "${workdir}/"

echo "building ${LOCAL_TAG} from ${IMAGE}"
if [[ -n "${platform}" ]]; then
  docker build \
    --platform "${platform}" \
    --build-arg "OPENFOAM_IMAGE=${IMAGE}" \
    -t "${LOCAL_TAG}" \
    "${ROOT}"
else
  docker build \
    --build-arg "OPENFOAM_IMAGE=${IMAGE}" \
    -t "${LOCAL_TAG}" \
    "${ROOT}"
fi

run_foam() {
  name="$1"
  cmd="$2"
  # /openfoam/run cds to $HOME, so the case command must cd to /work.
  if [[ -n "${platform}" ]]; then
    docker run --rm \
      --platform "${platform}" \
      -v "${workdir}:/work" \
      "${LOCAL_TAG}" \
      -c "cd /work && ${cmd}" \
      | tee "${workdir}/log.${name}"
  else
    docker run --rm \
      -v "${workdir}:/work" \
      "${LOCAL_TAG}" \
      -c "cd /work && ${cmd}" \
      | tee "${workdir}/log.${name}"
  fi
}

run_foam blockMesh blockMesh
run_foam icoFoam icoFoam

if ! grep -q '^End$' "${workdir}/log.icoFoam"; then
  echo "error: icoFoam log has no End marker" >&2
  exit 1
fi

echo "smoke-test: OK"
