# Local Mac (Apple Silicon)

CPU-only Docker path for an M1 or later. No CUDA.

## Docker Desktop

Install Docker Desktop and leave it on the native arm64 engine.

```bash
docker info --format '{{.Architecture}}'
```

Expect `aarch64`. `./scripts/smoke-test.sh` passes `--platform linux/arm64` when `uname -m` is `arm64` or `aarch64`, so an emulated amd64 default is not selected by accident.

The Dockerfile does not set a platform. It starts `FROM opencfd/openfoam-dev:2612`. Official dev images since `2306` publish both `linux/amd64` and `linux/arm64`. A Mac build uses the arm64 manifest once tag `2612` exists.

The image entrypoint is `/openfoam/run`. It sources the OpenFOAM environment, changes to the container home directory, and execs the command. The smoke script therefore runs:

```text
/openfoam/run -c 'cd /work && blockMesh'
```

Do not replace the entrypoint in the Dockerfile.

## Source worktree

```bash
./scripts/pull-source.sh
./scripts/setup-worktree.sh
```

| Variable | Default |
|----------|---------|
| `FOAM_GIT_URL` | `https://gitlab.com/openfoam/core/openfoam.git` |
| `FOAM_REF` | `OpenFOAM-v2612` |

`pull-source.sh` bare-clones into `upstream/openfoam.git` and fetches on later runs. It exits if `FOAM_REF` is not in the clone. `setup-worktree.sh` runs `git worktree add` into `worktrees/<ref>` and refuses to overwrite an existing directory. Neither script compiles OpenFOAM.

## Smoke case

`cases/cavity` is an original lid-driven cavity:

- 16×16×1 cells, unit square, thickness 0.1
- `nu = 0.01`, lid velocity `(1 0 0)`
- `icoFoam` from 0 to 0.05 with `deltaT` 0.005

```bash
./scripts/smoke-test.sh
```

The script copies the case to a temp directory, builds `openfoam-gpu:local`, and runs `blockMesh` then `icoFoam`. The repo copy of the case stays free of `polyMesh/` and time directories. Success is a log line `End`.

| Variable | Default |
|----------|---------|
| `OPENFOAM_IMAGE` | `opencfd/openfoam-dev:2612` |
| `LOCAL_TAG` | `openfoam-gpu:local` |

## Publication gap (checked 2026-12-17)

v2612 was announced on 16 December 2026: <https://www.openfoam.com/news/main-news/openfoam-v2612>.

On 17 December 2026:

- The public tag `OpenFOAM-v2612` was not on GitLab. The newest tag was `OpenFOAM-v2606`. Branch `OpenFOAM-v2612-rc` points at commit `4066bb3c` (`RELEASE: Updated version to v2612`).
- Docker Hub had no `2612` tag on `opencfd/openfoam-dev`, `opencfd/openfoam-default`, or `opencfd/openfoam-run`. The newest dev and default tag was `2512` (arm64 and amd64). The newest run tag was `2606` (arm64 and amd64). Release notes say distro packages and apptainer images are coming in January 2027.

Until those exist, the default scripts exit with that explanation. Check again with:

```bash
git ls-remote --tags https://gitlab.com/openfoam/core/openfoam.git 'OpenFOAM-v2612'
docker manifest inspect opencfd/openfoam-dev:2612
```

A deliberate override, which is an older release or the release-candidate branch:

```bash
FOAM_REF=OpenFOAM-v2612-rc ./scripts/pull-source.sh
FOAM_REF=OpenFOAM-v2612-rc ./scripts/setup-worktree.sh
OPENFOAM_IMAGE=opencfd/openfoam-dev:2512 ./scripts/smoke-test.sh
```

## Grok Build

`.grok/config.toml` is the project permission file. There is no MCP server. Select the sandbox with:

```bash
grok --sandbox openfoam-gpu
```

That profile extends `workspace`, allows network (Docker Hub and GitLab), and denies secret files. It does not deny the Docker socket. The socket is high privilege. Do not publish it.
