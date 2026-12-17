#!/usr/bin/env bash
# Add a git worktree of the official OpenFOAM source.
# Does not compile. Refuses to overwrite an existing directory.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
FOAM_REF="${FOAM_REF:-OpenFOAM-v2612}"
BARE="${ROOT}/upstream/openfoam.git"
# Branch names are a single path segment. A ref with a slash becomes a dash.
WORK_NAME="${FOAM_REF//\//-}"
WORK="${ROOT}/worktrees/${WORK_NAME}"

if ! command -v git >/dev/null 2>&1; then
  echo "error: git is not installed or not on PATH" >&2
  exit 1
fi

if [[ ! -d "${BARE}" ]]; then
  echo "error: bare clone missing at ${BARE}" >&2
  echo "Run ./scripts/pull-source.sh first." >&2
  exit 1
fi

if [[ -e "${WORK}" ]]; then
  echo "error: worktree path already exists: ${WORK}" >&2
  exit 1
fi

if ! git --git-dir="${BARE}" rev-parse --verify --quiet "${FOAM_REF}^{commit}" >/dev/null; then
  echo "error: ref ${FOAM_REF} is not in ${BARE}" >&2
  if [[ "${FOAM_REF}" == "OpenFOAM-v2612" ]]; then
    cat >&2 <<'EOF'
The public tag OpenFOAM-v2612 was not on GitLab on 2026-12-17.
Fetch another ref on purpose, then rerun this script:

  FOAM_REF=OpenFOAM-v2612-rc ./scripts/pull-source.sh
  FOAM_REF=OpenFOAM-v2612-rc ./scripts/setup-worktree.sh
EOF
  else
    echo "Fetch it with: FOAM_REF=${FOAM_REF} ./scripts/pull-source.sh" >&2
  fi
  exit 1
fi

mkdir -p "${ROOT}/worktrees"
git --git-dir="${BARE}" worktree add "${WORK}" "${FOAM_REF}"
echo "worktree: ${WORK}"
echo "OpenFOAM is not built by this script."
