#!/usr/bin/env bash
# Bare-clone or update the official OpenFOAM source.
# Does not check out a worktree and does not compile.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
FOAM_GIT_URL="${FOAM_GIT_URL:-https://gitlab.com/openfoam/core/openfoam.git}"
FOAM_REF="${FOAM_REF:-OpenFOAM-v2612}"
BARE="${ROOT}/upstream/openfoam.git"

if ! command -v git >/dev/null 2>&1; then
  echo "error: git is not installed or not on PATH" >&2
  exit 1
fi

mkdir -p "${ROOT}/upstream"

if [[ -d "${BARE}" ]]; then
  git --git-dir="${BARE}" fetch --tags --prune origin
else
  git clone --bare "${FOAM_GIT_URL}" "${BARE}"
fi

if ! git --git-dir="${BARE}" rev-parse --verify --quiet "${FOAM_REF}^{commit}" >/dev/null; then
  echo "error: ref ${FOAM_REF} is not in ${BARE}" >&2
  if [[ "${FOAM_REF}" == "OpenFOAM-v2612" ]]; then
    cat >&2 <<'EOF'
The public tag OpenFOAM-v2612 was not on GitLab on 2026-12-17.
The newest tag that day was OpenFOAM-v2606. Branch OpenFOAM-v2612-rc
contains the release commit. This script does not check that branch
out unless you set FOAM_REF:

  FOAM_REF=OpenFOAM-v2612-rc ./scripts/pull-source.sh
  FOAM_REF=OpenFOAM-v2612-rc ./scripts/setup-worktree.sh
EOF
  fi
  exit 1
fi

echo "source: ${FOAM_REF} is available in ${BARE}"
echo "next: ./scripts/setup-worktree.sh"
