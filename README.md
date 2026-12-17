# openfoam-gpu

OpenFOAM v2612 development environment for Nvidia GPU / CUDA work.

The local path in this repository runs OpenFOAM on the CPU, inside Docker, on a Mac with Apple Silicon (`linux/arm64`). GPU solver code is not in this tree. The skeleton is here so that work has a place to land: official source in a git worktree, a Dockerfile pinned to the official v2612 image, and a smoke case.

[vCFD](https://github.com/gpu7/vCFD) is a separate voice-driven OpenFOAM controller. This repository does not depend on it.

## Requirements

- macOS on Apple Silicon (M1 or later)
- [Docker Desktop](https://www.docker.com/products/docker-desktop/) using the native `linux/arm64` engine
- git

Confirm the engine is arm64 before a long pull:

```bash
docker info --format '{{.Architecture}}'
```

That should print `aarch64`. An `x86_64` result means Docker is emulating amd64, which is the slow path on an M1.

## Quick start

Fetch the official source and check it out in a worktree:

```bash
./scripts/pull-source.sh
./scripts/setup-worktree.sh
```

The bare clone is `upstream/openfoam.git`. The checkout is `worktrees/OpenFOAM-v2612`. Both directories are gitignored. Nothing is compiled.

Build the local CPU image and run the cavity smoke case:

```bash
./scripts/smoke-test.sh
```

The script builds `openfoam-gpu:local` from the Dockerfile and runs `blockMesh` then `icoFoam` on a copy of `cases/cavity`. Success is an `icoFoam` log that ends with `End`.

Details, including what to do while the v2612 tag and image are still unpublished, are in [docs/local-mac.md](docs/local-mac.md).

## GPU build on AWS

`scripts/aws/` builds OpenFOAM v2612 from source on one NVIDIA GPU in AWS. The default instance is `g4dn.xlarge` in `us-east-1` (one T4, $0.526/hour on 2026-12-17). The Mac Docker path above stays the local CPU path.

The scripts do not launch an instance unless you pass `--yes`. Step-by-step instructions, the price comparison, and how to stop the instance are in [docs/aws-gpu-setup.md](docs/aws-gpu-setup.md).

```bash
./scripts/aws/launch-gpu.sh --dry-run --key-name YOUR_KEY
```

## Upstream publication status

Checked 2026-12-17.

OpenFOAM v2612 was announced on 16 December 2026. On the following day:

- GitLab had no tag `OpenFOAM-v2612`. The newest public tag was `OpenFOAM-v2606`. The release commit is on branch `OpenFOAM-v2612-rc` in <https://gitlab.com/openfoam/core/openfoam>.
- Docker Hub had no `opencfd/openfoam-dev:2612`. The newest `opencfd/openfoam-dev` tag was `2512`, and that tag publishes `linux/arm64`. The release notes list distro packages and apptainer images as coming in January 2027.

`./scripts/pull-source.sh` and `./scripts/smoke-test.sh` stop when the pinned ref or image is missing. They do not switch to an older release. Set `FOAM_REF` or `OPENFOAM_IMAGE` yourself when you mean to use another ref:

```bash
FOAM_REF=OpenFOAM-v2612-rc ./scripts/pull-source.sh
FOAM_REF=OpenFOAM-v2612-rc ./scripts/setup-worktree.sh
OPENFOAM_IMAGE=opencfd/openfoam-dev:2512 ./scripts/smoke-test.sh
```

`2512` is an older OpenFOAM release. The image override is for a deliberate local run, not the pin this repository tracks.

## Layout

| Path | Role |
|------|------|
| `Dockerfile` | `opencfd/openfoam-dev:2612`, local CPU only |
| `scripts/pull-source.sh` | Bare-clone the official OpenFOAM Git repository |
| `scripts/setup-worktree.sh` | `git worktree add` for the pinned ref |
| `scripts/smoke-test.sh` | Build the image and run `cases/cavity` |
| `cases/cavity/` | Small original lid-driven cavity (`icoFoam`) |
| `docs/local-mac.md` | Mac M1 Docker and worktree steps |
| `scripts/aws/` | Launch, CUDA setup, GPU build, smoke test, and stop for one EC2 GPU |
| `docs/aws-gpu-setup.md` | AWS GPU steps, price, and how to stop |
| `upstream/` | Gitignored bare clone |
| `worktrees/` | Gitignored OpenFOAM checkout |
| `.grok/config.toml` | Grok Build permissions for this repo |
| `AGENTS.md` | Rules for coding agents |

## Grok Build

`.grok/config.toml` holds project permissions. This repository has no MCP server. The opt-in sandbox profile is `openfoam-gpu`:

```bash
grok --sandbox openfoam-gpu
```

## License

MIT for the files in this repository. OpenFOAM is GPLv3 and is not included. See [NOTICE](NOTICE).
