# AGENTS.md — openfoam-gpu

Project rules for AI coding agents working in this repository.
Keep this file actionable. Prefer links to `README.md` and `docs/local-mac.md` over duplicating them.

Adapted from the agent rules in [gpu7/vCFD](https://github.com/gpu7/vCFD). This repo is an OpenFOAM v2612 working tree and local Mac Docker path, not the voice MCP controller.

---

## 1. Project overview and goals

**openfoam-gpu** is the development environment for OpenFOAM v2612.

The committed scope is:

- A Dockerfile based on the official `opencfd/openfoam-dev:2612` image, for CPU runs on a Mac M1 (`linux/arm64`).
- Scripts that clone the official source from GitLab and add a git worktree.
- A small original cavity case used as a smoke test.
- `scripts/aws/` to build that source with `nvc++ -stdpar` on one EC2 GPU. The operator launches the instance. Agents do not, unless the user asked to run `launch-gpu.sh`.

### Goals

- Keep the v2612 pin explicit. The Mac scripts do not fall back to `2512`, `2606`, or another tag. `scripts/aws/build-openfoam.sh` tries tag `OpenFOAM-v2612`, then branch `OpenFOAM-v2612-rc`, and prints which ref it used.
- Keep OpenFOAM source out of git. Local checkouts belong in `upstream/` and `worktrees/`. The EC2 clone belongs on the instance, under `$HOME/OpenFOAM/`.
- Leave a local CPU path that an M1 can run once the official image exists.
- Keep the AWS default instance at `g4dn.xlarge` in `us-east-1` unless the user asks for a different type.

### Non-goals (unless explicitly requested)

- CUDA packages, `--gpus`, or an Nvidia base image in the Mac Dockerfile. GPU builds stay in `scripts/aws/`.
- Vendoring or forking OpenFOAM into this repository's history.
- An MCP server or voice agent. Those live in vCFD.
- Compiling OpenFOAM inside `pull-source.sh` or `setup-worktree.sh`.
- Launching, stopping, or terminating an EC2 instance unless the user asked to run those scripts.

### Key paths

| Path | Role |
|------|------|
| `Dockerfile` | Official dev image pin. Upstream entrypoint stays `/openfoam/run`. |
| `scripts/pull-source.sh` | Bare clone into `upstream/openfoam.git` |
| `scripts/setup-worktree.sh` | Worktree under `worktrees/` |
| `scripts/smoke-test.sh` | Docker build and `cases/cavity` |
| `cases/cavity/` | `icoFoam` lid-driven cavity. Track `0/`. Ignore later times and `polyMesh/`. |
| `docs/local-mac.md` | Mac M1 steps and the publication gap |
| `scripts/aws/launch-gpu.sh` | Opt-in EC2 launch. Requires `--yes`. |
| `scripts/aws/setup-cuda.sh` | NVIDIA driver and CUDA toolkit on the instance |
| `scripts/aws/build-openfoam.sh` | HPC SDK, clone, GPU arch patch, `Allwmake` |
| `scripts/aws/smoke-test-gpu.sh` | Cavity copy on the GPU. Prints `GPU: used` or `GPU: not used`. |
| `scripts/aws/stop-gpu.sh` | Stop (default) or `--terminate`. Requires `--yes`. |
| `docs/aws-gpu-setup.md` | Instance choice, cost, and the operator steps |
| `.grok/config.toml` | Permissions. No MCP server in this repo. |
| `.grok/sandbox.toml` | Opt-in profile `openfoam-gpu` |

`FOAM_REF` defaults to `OpenFOAM-v2612`. `OPENFOAM_IMAGE` defaults to `opencfd/openfoam-dev:2612`. As of 2026-12-17 the public Git tag and the Docker tag were not published. See `docs/local-mac.md` before treating a missing-ref or missing-image exit as a script bug.

---

## 2. Agent rules

### Source and worktrees

- Run `./scripts/pull-source.sh` and `./scripts/setup-worktree.sh` when a task needs the OpenFOAM tree.
- Do not `git add` `upstream/` or `worktrees/`.
- Do not commit OpenFOAM `platforms/`, `lnInclude/`, `processor*/`, `postProcessing/`, `constant/polyMesh/`, or solver time directories.
- Patches to OpenFOAM belong in the worktree, or in the EC2 clone when `build-openfoam.sh` retargets `-gpu=cc90`. They are not commits of this repository.

### AWS

- `./scripts/aws/launch-gpu.sh` and `./scripts/aws/stop-gpu.sh` spend money on the operator's AWS account. Do not run them unless the user asked. `--dry-run` does not call EC2.
- Do not commit `.aws/` or any OpenFOAM tree created on the instance.
- Do not widen SSH beyond the operator's current `/32`, and do not add an IAM role, in the launch script.
- CI shellchecks these scripts. CI does not call AWS.

### Docker

- The local image is CPU-only. Do not add `--gpus`, CUDA packages, or an Nvidia base image unless the task asks for GPU work.
- On Apple Silicon, build and run `linux/arm64`. Do not switch the Dockerfile to amd64 to make a pull succeed.
- `./scripts/smoke-test.sh` is the smoke path. It copies the case to a temp directory so the run does not dirty `cases/cavity/`.

### Secrets and git

- Never commit `.env`, key, or token files. `.env.example` is safe; `.env` is not.
- Do not force-push. Do not push `master` or `main` unless the user asked.
- Default branch is `master`.

### Checks

- `shellcheck scripts/*.sh scripts/aws/*.sh` and `bash -n scripts/*.sh scripts/aws/*.sh` before a PR.
- A full Docker smoke run needs `opencfd/openfoam-dev:2612` on Docker Hub. CI does not pull it.
- `docker manifest inspect opencfd/openfoam-dev:2612` is the check for whether the official image exists. A missing manifest is an upstream gap, not a failed pin.
