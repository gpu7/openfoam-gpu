#!/usr/bin/env bash
# Stop or terminate the instance recorded by launch-gpu.sh.
# Default is stop-instances. --terminate terminates. Requires --yes.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
STATE_FILE="${ROOT}/.aws/openfoam-gpu-instance"

REGION=""
INSTANCE_ID=""
YES=0
DRY_RUN=0
TERMINATE=0

die() {
  echo "error: $*" >&2
  exit 1
}

usage() {
  cat <<EOF
Usage: ./scripts/aws/stop-gpu.sh --yes [--terminate] [--instance-id i-...]

Reads ${STATE_FILE} when --instance-id is omitted.
Line 1 is the instance id, line 2 the region, line 3 the security group id.

  --yes            Call EC2. Without this flag the script exits.
  --dry-run        Print the action and exit. Does not call AWS.
  --terminate      Terminate the instance and delete its security group.
                   The gp3 root volume is deleted with the instance
                   (DeleteOnTermination was set at launch).
  --instance-id    Override the state file.
  --region         Override the state file. Default: line 2, else AWS_REGION,
                   else us-east-1.

Stop ends the on-demand hourly charge (g4dn.xlarge was \$0.526/hour in
us-east-1 on 2026-12-17). The root volume keeps billing until terminate,
about \$0.08/GB-month (about \$12/month for 150 GB).
EOF
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --yes) YES=1; shift ;;
    --dry-run) DRY_RUN=1; shift ;;
    --terminate) TERMINATE=1; shift ;;
    --instance-id)
      [[ $# -ge 2 ]] || die "--instance-id needs an id"
      INSTANCE_ID="$2"
      shift 2
      ;;
    --region)
      [[ $# -ge 2 ]] || die "--region needs a region"
      REGION="$2"
      shift 2
      ;;
    -h|--help) usage; exit 0 ;;
    *) die "unknown argument: $1" ;;
  esac
done

sg_id=""
if [[ -z "${INSTANCE_ID}" && -f "${STATE_FILE}" ]]; then
  INSTANCE_ID="$(sed -n '1p' "${STATE_FILE}" | tr -d '[:space:]')"
  if [[ -z "${REGION}" ]]; then
    REGION="$(sed -n '2p' "${STATE_FILE}" | tr -d '[:space:]')"
  fi
  sg_id="$(sed -n '3p' "${STATE_FILE}" | tr -d '[:space:]')"
fi
REGION="${REGION:-${AWS_REGION:-us-east-1}}"

case "${INSTANCE_ID}" in
  i-[0-9a-f]*) ;;
  *) die "no instance id. Pass --instance-id or launch with ./scripts/aws/launch-gpu.sh --yes first." ;;
esac
case "${REGION}" in
  [a-z][a-z0-9-]*[0-9]) ;;
  *) die "region looks wrong: ${REGION}" ;;
esac

action="stop"
if [[ "${TERMINATE}" -eq 1 ]]; then
  action="terminate"
fi

if [[ "${DRY_RUN}" -eq 1 ]]; then
  echo "dry-run: would ${action} ${INSTANCE_ID} in ${REGION}"
  if [[ "${TERMINATE}" -eq 1 && -n "${sg_id}" ]]; then
    echo "dry-run: would delete security group ${sg_id} after the instance terminates"
  fi
  exit 0
fi

if [[ "${YES}" -ne 1 ]]; then
  die "refusing to ${action} ${INSTANCE_ID}. Re-run with --dry-run to print the action, or --yes to ${action}."
fi

command -v aws >/dev/null 2>&1 || die "aws is not installed or not on PATH"

if [[ "${TERMINATE}" -eq 1 ]]; then
  echo "Terminating ${INSTANCE_ID} in ${REGION}."
  echo "The root volume is deleted with the instance, which ends the EBS charge for that volume."
  aws ec2 terminate-instances --region "${REGION}" --instance-ids "${INSTANCE_ID}" >/dev/null
  aws ec2 wait instance-terminated --region "${REGION}" --instance-ids "${INSTANCE_ID}"
  if [[ -n "${sg_id}" ]]; then
    if ! aws ec2 delete-security-group --region "${REGION}" --group-id "${sg_id}"; then
      echo "warning: instance terminated, but security group ${sg_id} was not deleted" >&2
    fi
  fi
  if [[ -f "${STATE_FILE}" ]]; then
    state_id="$(sed -n '1p' "${STATE_FILE}" | tr -d '[:space:]')"
    if [[ "${state_id}" == "${INSTANCE_ID}" ]]; then
      rm -f "${STATE_FILE}"
    fi
  fi
  echo "terminated ${INSTANCE_ID}"
else
  echo "Stopping ${INSTANCE_ID} in ${REGION}."
  echo "On-demand compute billing stops. The gp3 root volume keeps billing until you terminate (about \$0.08/GB-month)."
  aws ec2 stop-instances --region "${REGION}" --instance-ids "${INSTANCE_ID}" >/dev/null
  aws ec2 wait instance-stopped --region "${REGION}" --instance-ids "${INSTANCE_ID}"
  echo "stopped ${INSTANCE_ID}"
  echo "Start it again later with:"
  echo "  aws ec2 start-instances --region ${REGION} --instance-ids ${INSTANCE_ID}"
  echo "The public IP changes after a stop. Terminate with:"
  echo "  ./scripts/aws/stop-gpu.sh --terminate --yes"
fi
