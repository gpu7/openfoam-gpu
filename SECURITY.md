# Security Policy

## Scope

openfoam-gpu is a development skeleton for OpenFOAM v2612. It clones upstream source into gitignored directories and runs the official OpenFOAM Docker image on a Mac. `scripts/aws/` can launch one GPU instance, install a driver, and build OpenFOAM there. The operator runs those scripts. CI does not.

This policy covers the scripts, Dockerfile, case dictionaries, and agent rules in this repository.

## Supported versions

Security fixes land on the default branch (`master`).

## Reporting a vulnerability

Do not open a public GitHub issue for a security-sensitive finding.

Prefer one of:

1. GitHub private vulnerability reporting for this repository (Security tab → Report a vulnerability), or
2. Email the maintainer via the address on the [GitHub profile](https://github.com/gpu7) if private reporting is unavailable.

## What not to commit

- `.env` files, private keys, tokens, or cloud credentials. AWS access keys stay in the operator's AWS CLI config, not in this repository.
- `.aws/`, which holds the instance id written by `scripts/aws/launch-gpu.sh`
- The OpenFOAM clone under `upstream/` or a worktree under `worktrees/`, and the clone the EC2 build writes under `$HOME/OpenFOAM/`
- Solver output: `processor*/`, `postProcessing/`, `constant/polyMesh/`, time directories, `log.*`

The Docker socket used by the local smoke test is high privilege. Do not publish it or mount extra host paths into the OpenFOAM container.

`launch-gpu.sh` opens TCP 22 only to the operator's current public IPv4 address as a `/32`. It does not attach an IAM role. CI does not run it. Stop the instance when the build is finished. Terminate it to end EBS billing. See [docs/aws-gpu-setup.md](docs/aws-gpu-setup.md).
