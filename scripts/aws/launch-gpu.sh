#!/usr/bin/env bash
# Launch one Ubuntu 24.04 GPU instance for an OpenFOAM v2612 build.
# Refuses to call EC2 unless --yes is passed. --dry-run prints the request.
# Does not install CUDA and does not compile. User-data only clones this repo.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
STATE_FILE="${ROOT}/.aws/openfoam-gpu-instance"

REGION="${AWS_REGION:-us-east-1}"
INSTANCE_TYPE="${INSTANCE_TYPE:-g4dn.xlarge}"
VOLUME_SIZE="${VOLUME_SIZE:-150}"
KEY_NAME="${KEY_NAME:-}"
REPO_URL="${REPO_URL:-https://github.com/gpu7/openfoam-gpu.git}"
SSM_AMI_PARAMETER="/aws/service/canonical/ubuntu/server/24.04/stable/current/amd64/hvm/ebs-gp3/ami-id"

YES=0
DRY_RUN=0
userdata=""
sg_id=""
instance_id=""

die() {
  echo "error: $*" >&2
  exit 1
}

usage() {
  cat <<EOF
Usage: ./scripts/aws/launch-gpu.sh --key-name NAME [--yes | --dry-run]

Launches one ${INSTANCE_TYPE} instance in ${REGION} (Ubuntu 24.04 amd64,
${VOLUME_SIZE} GB gp3 root, SSH from the current public IPv4 /32 only).
On-demand price checked 2026-12-17: g4dn.xlarge is \$0.526/hour.
Stopping the instance ends that charge. The root volume keeps billing
until the instance is terminated.

  --yes            Call EC2. Without this flag the script exits.
  --dry-run        Print the request and exit. Does not call AWS.
  --key-name NAME  EC2 key pair in the region. Or set KEY_NAME.
  --region REGION  Default: ${REGION} (or AWS_REGION).
  --instance-type  Default: g4dn.xlarge. Set FOAM_GPU_CC on the instance
                   if you pick a GPU other than the T4 (cc 7.5).

The instance id is written to .aws/openfoam-gpu-instance (gitignored).
EOF
}

cleanup() {
  status=$?
  if [[ -n "${userdata}" ]]; then
    rm -f "${userdata}"
  fi
  if [[ "${status}" -ne 0 && -n "${sg_id}" && -z "${instance_id}" ]]; then
    echo "launch failed; deleting unused security group ${sg_id}" >&2
    aws ec2 delete-security-group --region "${REGION}" --group-id "${sg_id}" || true
  fi
}
trap cleanup EXIT

while [[ $# -gt 0 ]]; do
  case "$1" in
    --yes) YES=1; shift ;;
    --dry-run) DRY_RUN=1; shift ;;
    --key-name)
      [[ $# -ge 2 ]] || die "--key-name needs a name"
      KEY_NAME="$2"
      shift 2
      ;;
    --region)
      [[ $# -ge 2 ]] || die "--region needs a region"
      REGION="$2"
      shift 2
      ;;
    --instance-type)
      [[ $# -ge 2 ]] || die "--instance-type needs a type"
      INSTANCE_TYPE="$2"
      shift 2
      ;;
    -h|--help) usage; exit 0 ;;
    *) die "unknown argument: $1" ;;
  esac
done

case "${KEY_NAME}" in
  ""|*[!A-Za-z0-9._-]*) die "set --key-name or KEY_NAME to an EC2 key pair name" ;;
esac
case "${REGION}" in
  [a-z][a-z0-9-]*[0-9]) ;;
  *) die "region looks wrong: ${REGION}" ;;
esac
case "${INSTANCE_TYPE}" in
  [a-z][a-z0-9]*\.[a-z0-9]*) ;;
  *) die "instance type looks wrong: ${INSTANCE_TYPE}" ;;
esac
case "${VOLUME_SIZE}" in
  ''|*[!0-9]*) die "VOLUME_SIZE must be an integer number of GB" ;;
esac
if [[ "${VOLUME_SIZE}" -lt 100 ]]; then
  die "root volume must be at least 100 GB (the HPC SDK tarball is about 7.5 GB)"
fi
case "${REPO_URL}" in
  https://*) ;;
  *) die "REPO_URL must start with https://" ;;
esac
case "${REPO_URL}" in
  *[\ \"\'\`\$\;\|\&]*) die "REPO_URL contains a character this script will not put in user-data" ;;
esac

if [[ "${DRY_RUN}" -eq 1 ]]; then
  cat <<EOF
dry-run: no AWS calls, no instance.

region:          ${REGION}
instance type:   ${INSTANCE_TYPE}
key pair:        ${KEY_NAME}
root volume:     ${VOLUME_SIZE} GB gp3, encrypted, delete on termination
AMI parameter:   ${SSM_AMI_PARAMETER}
SSH:             tcp/22 from the address returned by https://checkip.amazonaws.com /32
IAM role:        none
user-data:       apt-get install git, then clone ${REPO_URL} to /home/ubuntu/openfoam-gpu
state file:      ${STATE_FILE}

Resolved command shape:

  aws ssm get-parameter --region ${REGION} --name ${SSM_AMI_PARAMETER} --query Parameter.Value --output text
  aws ec2 run-instances --region ${REGION} --image-id <ami> --instance-type ${INSTANCE_TYPE} \\
    --key-name ${KEY_NAME} --security-group-ids <sg-limited-to-your-ip> \\
    --block-device-mappings DeviceName=/dev/sda1,Ebs={VolumeSize=${VOLUME_SIZE},VolumeType=gp3,DeleteOnTermination=true,Encrypted=true} \\
    --metadata-options HttpTokens=required,HttpEndpoint=enabled

Re-run with --yes to launch. See docs/aws-gpu-setup.md.
EOF
  exit 0
fi

if [[ "${YES}" -ne 1 ]]; then
  die "refusing to launch an EC2 instance. Re-run with --dry-run to print the request, or --yes to launch."
fi

command -v aws >/dev/null 2>&1 || die "aws is not installed or not on PATH"
command -v curl >/dev/null 2>&1 || die "curl is not installed or not on PATH"
aws sts get-caller-identity --output text >/dev/null

if [[ -f "${STATE_FILE}" ]]; then
  old_id="$(sed -n '1p' "${STATE_FILE}" | tr -d '[:space:]')"
  old_region="$(sed -n '2p' "${STATE_FILE}" | tr -d '[:space:]')"
  old_region="${old_region:-${REGION}}"
  if [[ -n "${old_id}" ]]; then
    describe_err="$(mktemp "${TMPDIR:-/tmp}/openfoam-gpu-describe.XXXXXX")"
    if ! old_state="$(aws ec2 describe-instances \
      --region "${old_region}" \
      --instance-ids "${old_id}" \
      --query 'Reservations[0].Instances[0].State.Name' \
      --output text 2>"${describe_err}")"; then
      if grep -q 'InvalidInstanceID.NotFound' "${describe_err}"; then
        old_state="terminated"
      else
        cat "${describe_err}" >&2
        rm -f "${describe_err}"
        die "could not query existing instance ${old_id}"
      fi
    fi
    rm -f "${describe_err}"
    case "${old_state}" in
      pending|running|stopping|stopped)
        die "${old_id} in ${old_region} is ${old_state}. Terminate it (./scripts/aws/stop-gpu.sh --terminate --yes) before launching another."
        ;;
    esac
  fi
fi

public_ip="$(curl -fsS --max-time 10 https://checkip.amazonaws.com | tr -d '[:space:]')"
case "${public_ip}" in
  [0-9]*.[0-9]*.[0-9]*.[0-9]*) ;;
  *) die "could not read a public IPv4 address from checkip.amazonaws.com" ;;
esac
if [[ "${public_ip}" == "0.0.0.0" ]]; then
  die "refusing to open SSH to 0.0.0.0/32"
fi

ami="$(aws ssm get-parameter \
  --region "${REGION}" \
  --name "${SSM_AMI_PARAMETER}" \
  --query Parameter.Value \
  --output text)"
case "${ami}" in
  ami-[0-9a-f]*) ;;
  *) die "SSM parameter ${SSM_AMI_PARAMETER} did not return an AMI id (got '${ami}')" ;;
esac

vpc_id="$(aws ec2 describe-vpcs \
  --region "${REGION}" \
  --filters Name=is-default,Values=true \
  --query 'Vpcs[0].VpcId' \
  --output text)"
case "${vpc_id}" in
  vpc-*) ;;
  *) die "no default VPC in ${REGION}. This script launches into the default VPC." ;;
esac

sg_name="openfoam-gpu-$(date +%Y%m%d%H%M%S)"
sg_id="$(aws ec2 create-security-group \
  --region "${REGION}" \
  --group-name "${sg_name}" \
  --description "openfoam-gpu SSH from the operator address" \
  --vpc-id "${vpc_id}" \
  --tag-specifications 'ResourceType=security-group,Tags=[{Key=Name,Value=openfoam-gpu},{Key=Project,Value=openfoam-gpu}]' \
  --query GroupId \
  --output text)"
case "${sg_id}" in
  sg-*) ;;
  *) die "create-security-group did not return a group id" ;;
esac

aws ec2 authorize-security-group-ingress \
  --region "${REGION}" \
  --group-id "${sg_id}" \
  --protocol tcp \
  --port 22 \
  --cidr "${public_ip}/32" >/dev/null

userdata="$(mktemp "${TMPDIR:-/tmp}/openfoam-gpu-userdata.XXXXXX")"
cat >"${userdata}" <<EOF
#!/bin/bash
set -euxo pipefail
export DEBIAN_FRONTEND=noninteractive
apt-get update
apt-get install -y git
install -d -o ubuntu -g ubuntu /home/ubuntu
if [[ ! -d /home/ubuntu/openfoam-gpu/.git ]]; then
  sudo -u ubuntu git clone ${REPO_URL} /home/ubuntu/openfoam-gpu
fi
EOF

instance_id="$(aws ec2 run-instances \
  --region "${REGION}" \
  --image-id "${ami}" \
  --instance-type "${INSTANCE_TYPE}" \
  --key-name "${KEY_NAME}" \
  --security-group-ids "${sg_id}" \
  --block-device-mappings "DeviceName=/dev/sda1,Ebs={VolumeSize=${VOLUME_SIZE},VolumeType=gp3,DeleteOnTermination=true,Encrypted=true}" \
  --user-data "file://${userdata}" \
  --metadata-options 'HttpTokens=required,HttpEndpoint=enabled' \
  --tag-specifications 'ResourceType=instance,Tags=[{Key=Name,Value=openfoam-gpu},{Key=Project,Value=openfoam-gpu}]' \
  --count 1 \
  --query 'Instances[0].InstanceId' \
  --output text)"
case "${instance_id}" in
  i-*) ;;
  *) die "run-instances did not return an instance id (got '${instance_id}')" ;;
esac

mkdir -p "${ROOT}/.aws"
umask 077
cat >"${STATE_FILE}" <<EOF
${instance_id}
${REGION}
${sg_id}
EOF

echo "launched ${instance_id} (${INSTANCE_TYPE}) in ${REGION}"
echo "waiting until it is running"
aws ec2 wait instance-running --region "${REGION}" --instance-ids "${instance_id}"

ip=""
attempt=0
while [[ "${attempt}" -lt 30 ]]; do
  ip="$(aws ec2 describe-instances \
    --region "${REGION}" \
    --instance-ids "${instance_id}" \
    --query 'Reservations[0].Instances[0].PublicIpAddress' \
    --output text)"
  case "${ip}" in
    [0-9]*.[0-9]*.[0-9]*.[0-9]*) break ;;
  esac
  attempt=$((attempt + 1))
  sleep 5
done

echo "instance:  ${instance_id}"
echo "region:    ${REGION}"
echo "type:      ${INSTANCE_TYPE}"
echo "ssh cidr:  ${public_ip}/32"
echo "state:     ${STATE_FILE}"
if [[ -n "${ip}" ]]; then
  echo "ssh:       ssh ubuntu@${ip}"
else
  echo "public IP is not available yet. Query it with:"
  echo "  aws ec2 describe-instances --region ${REGION} --instance-ids ${instance_id} --query 'Reservations[0].Instances[0].PublicIpAddress' --output text"
fi
cat <<EOF

Use the private key for EC2 key pair ${KEY_NAME}. Wait until cloud-init finishes the clone:

  cloud-init status --wait
  cd ~/openfoam-gpu
  ./scripts/aws/setup-cuda.sh
  sudo reboot

SSH back in, then:

  cd ~/openfoam-gpu
  ./scripts/aws/setup-cuda.sh
  ./scripts/aws/build-openfoam.sh
  ./scripts/aws/smoke-test-gpu.sh

On-demand g4dn.xlarge was \$0.526/hour in us-east-1 on 2026-12-17.
When you are finished, from this laptop:

  ./scripts/aws/stop-gpu.sh --yes

Stop ends the hourly charge. The ${VOLUME_SIZE} GB gp3 volume keeps billing until:

  ./scripts/aws/stop-gpu.sh --terminate --yes
EOF
