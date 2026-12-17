# Security Policy

## Scope

openfoam-gpu is a local development skeleton for OpenFOAM v2612. It clones upstream source into gitignored directories and runs the official OpenFOAM Docker image. It does not vendor OpenFOAM, and it does not ship GPU code.

This policy covers the scripts, Dockerfile, case dictionaries, and agent rules in this repository.

## Supported versions

Security fixes land on the default branch (`master`).

## Reporting a vulnerability

Do not open a public GitHub issue for a security-sensitive finding.

Prefer one of:

1. GitHub private vulnerability reporting for this repository (Security tab → Report a vulnerability), or
2. Email the maintainer via the address on the [GitHub profile](https://github.com/gpu7) if private reporting is unavailable.

## What not to commit

- `.env` files, private keys, tokens, or cloud credentials
- The OpenFOAM clone under `upstream/` or a worktree under `worktrees/`
- Solver output: `processor*/`, `postProcessing/`, `constant/polyMesh/`, time directories, `log.*`

The Docker socket used by the local smoke test is high privilege. Do not publish it or mount extra host paths into the OpenFOAM container.
