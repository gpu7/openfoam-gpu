# OpenFOAM v2612 on one AWS GPU

Scripts in `scripts/aws/` build OpenFOAM v2612 from the official GitLab source on a single NVIDIA GPU. Running the scripts here does not start an instance. `launch-gpu.sh` calls EC2 only when you pass `--yes`.

Checked 2026-12-17. Prices are us-east-1, Linux, shared tenancy, on demand. Confirm them in the AWS console before you launch. They change.

## Instance

`g4dn.xlarge` is the default. It is the cheapest current instance type in us-east-1 that exposes a full NVIDIA GPU to the Tesla driver and can run this OpenFOAM build.

| Instance | GPU | Compute capability | VRAM | On-demand |
|----------|-----|--------------------|------|-----------|
| `g4dn.xlarge` | T4 | 7.5 | 16 GB | $0.526/hour |
| `g6.xlarge` | L4 | 8.9 | 24 GB | $0.8048/hour |
| `g5.xlarge` | A10G | 8.6 | 24 GB | $1.006/hour |

`g4dn.xlarge` is 4 vCPU and 16 GiB of RAM, plus a 125 GB instance store that these scripts do not use. The root disk is a separate 150 GB gp3 volume.

These were not selected:

- `g6f.xlarge` is cheaper (about $0.24–$0.34/hour) and is a fractional GRID vGPU, about 3 GB of an L4. AWS documents the Tesla driver as unsupported there. `nvc++ -stdpar` needs a full GPU.
- `g4ad` is AMD. `g5g` is Arm (T4G). The rules this build uses are `wmake/rules/linux64Nvidia-gpu` on x86_64.

`g6.xlarge` and `g5.xlarge` are viable. Pass `--instance-type`. On the instance, `build-openfoam.sh` reads the live compute capability from `nvidia-smi` unless you set `FOAM_GPU_CC` (digits only: `75`, `86`, `89`).

Spot is cheaper (a T4 was near $0.29/hour that day) and is not the default. `Allwmake` with `nvc++ -stdpar` on 4 vCPU takes several hours, and a spot interruption throws that away.

## What you pay

- While the instance is running: $0.526/hour for `g4dn.xlarge`.
- `./scripts/aws/stop-gpu.sh --yes` stops the instance. The hourly charge stops. The public IP is released.
- The 150 GB gp3 root volume keeps billing until you terminate. gp3 is about $0.08/GB-month, so 150 GB is about $12/month.
- `./scripts/aws/stop-gpu.sh --terminate --yes` deletes the instance and that volume (`DeleteOnTermination` is set at launch).

Stopping is the right end of a work session. Terminate when you do not need the disk.

## Why the compile flags change

On `OpenFOAM-v2612-rc`, `WM_COMPILER=Nvidia-gpu` selects `nvc++` from the NVIDIA HPC SDK. That is not `nvcc` from the CUDA toolkit. The shipped rule is:

```text
nvc++ -std=c++17 -stdpar=gpu -gpu=cc90,mem:unified,managed
```

`cc90` is Hopper (H100). A T4 is `cc75`. `build-openfoam.sh` rewrites that one `-gpu=` flag in the clone before `Allwmake`. The clone is `$HOME/OpenFOAM/OpenFOAM-v2612` on the instance and is not committed to this repository.

`FOAM_GPU_MEM` defaults to `mem:managed` when the capability is below 80. CUDA unified memory through HMM is an Ampere-and-later feature, and the T4 is Turing. Set `FOAM_GPU_MEM=mem:unified,managed` on `cc80+` if you want the upstream string. The script already does that when the detected capability is 80 or higher.

`WM_BUILD_TAG=-cc75` (or whatever was detected) keeps that build in its own platform directory. A full rebuild on 4 vCPU takes several hours. `WM_NCOMPPROCS` defaults to 2 because 16 GiB is tight; the script adds a 16 GiB swap file when available RAM is under 20 GiB.

## Prerequisites

- AWS CLI, authenticated (`aws sts get-caller-identity`).
- An EC2 key pair in `us-east-1`. The `.pem` stays on your laptop. Do not commit it.
- A service quota for On-Demand G and VT instances of at least 4 vCPUs in `us-east-1` (`g4dn.xlarge` is 4 vCPU).
- A default VPC in `us-east-1`. The launch script uses it and does not attach an IAM role.
- Your laptop has a public IPv4 address. SSH is opened only to that address as a `/32`. If your address changes, add a new rule to the security group id on line 3 of `.aws/openfoam-gpu-instance`.

Preview the request without calling AWS:

```bash
./scripts/aws/launch-gpu.sh --dry-run --key-name YOUR_KEY
```

## Launch

From a clone of this repository on your laptop:

```bash
./scripts/aws/launch-gpu.sh --yes --key-name YOUR_KEY
```

The script writes `.aws/openfoam-gpu-instance` (gitignored):

1. Instance id
2. Region
3. Security group id

User-data installs `git` and clones `https://github.com/gpu7/openfoam-gpu.git` to `/home/ubuntu/openfoam-gpu`. It does not install the driver and it does not compile.

SSH with the private key for `YOUR_KEY`, then wait for the clone:

```bash
ssh ubuntu@THE_PUBLIC_IP
cloud-init status --wait
cd ~/openfoam-gpu
```

## Driver

```bash
./scripts/aws/setup-cuda.sh
sudo reboot
```

HPC SDK 26.11 / CUDA 13.4 needs NVIDIA driver **580.65.06** or newer. The script installs `nvidia-driver-580-open` (or `cuda-drivers-580` if that is the package the repo actually publishes) and `cuda-toolkit-13-4` from NVIDIA's Ubuntu 24.04 apt repository. The open kernel modules cover the T4 from the R560 series onward.

The first run often exits because the module is not loaded yet. Reboot, SSH back in (the public IP is unchanged until you stop), and run it again. It must print `nvidia-smi` output before you build.

## Build

`tmux` is installed with the build packages. Use it so a dropped SSH session does not kill `Allwmake`:

```bash
tmux
cd ~/openfoam-gpu
./scripts/aws/build-openfoam.sh
```

The script:

1. Installs compilers and libraries from Ubuntu: `build-essential`, `gfortran` (the HPC SDK installer requires it), `flex`, `bison`, `cmake`, `zlib1g-dev`, `libfftw3-dev`, `libopenmpi-dev`, `openmpi-bin`, `libscotch-dev`, `libptscotch-dev`, `python3`.
2. Downloads NVIDIA HPC SDK 26.11 (about 7.5 GB) from `nvhpc_2026_2611_Linux_x86_64_cuda_13.4.tar.gz` and installs it under `/opt/nvidia/hpc_sdk` with `NVHPC_SILENT=true`. Skips the download when `nvc++` is already installed.
3. Clones `https://gitlab.com/openfoam/core/openfoam.git` to `$HOME/OpenFOAM/OpenFOAM-v2612`. Uses tag `OpenFOAM-v2612` when that tag exists, otherwise branch `OpenFOAM-v2612-rc`, and prints which ref it used. The Mac scripts in `scripts/pull-source.sh` still stop when the tag is missing. This fallback is only in the AWS build script.
4. Points Scotch and FFTW at the Ubuntu packages and does not compile ThirdParty.
5. Rewrites the `-gpu=` flag, writes `etc/prefs.sh` (`WM_COMPILER=Nvidia-gpu`, `WM_MPLIB=SYSTEMOPENMPI`, `WM_BUILD_TAG`), and runs `./Allwmake -j 2 -s`.

Detach from tmux with `Ctrl-b` then `d`. Reattach with `tmux attach`.

## Smoke test

```bash
cd ~/openfoam-gpu
./scripts/aws/smoke-test-gpu.sh
```

The script copies `cases/cavity` to a temp directory. In that copy only, the mesh becomes 64×64 and the pressure preconditioner becomes `aDIC` (the offloadable DIC variant from the v2612 GPU notes). `cases/cavity` in git is unchanged. It runs `blockMesh` and `icoFoam` (end time 0.05, deltaT 0.005) and samples `nvidia-smi` during the solve.

- `GPU: used` means a compute process appeared, or GPU memory rose by at least 64 MiB, and the log contains `End`.
- `GPU: not used` means `icoFoam` finished and the GPU stayed idle. The script exits non-zero.
- The script also exits non-zero when `icoFoam` does not finish.

A 64×64 cavity is a small mesh. The line reports that the GPU was entered. It is not a performance result. The first `stdpar` launch spends time loading the CUDA context, which is usually enough for the sampler to see it.

## Stop

Back on the laptop, from this repository:

```bash
./scripts/aws/stop-gpu.sh --yes
```

Start the same instance later (the public IP will be different):

```bash
aws ec2 start-instances --region us-east-1 --instance-ids "$(sed -n '1p' .aws/openfoam-gpu-instance)"
```

Delete the instance and the root volume when you are done with the disk:

```bash
./scripts/aws/stop-gpu.sh --terminate --yes
```

Both commands refuse to call EC2 without `--yes`. `--dry-run` prints the action.

## Overrides

| Variable | Default | Where |
|----------|---------|--------|
| `AWS_REGION` | `us-east-1` | laptop, launch and stop |
| `INSTANCE_TYPE` | `g4dn.xlarge` | laptop, launch |
| `VOLUME_SIZE` | `150` | laptop, launch, GB |
| `KEY_NAME` | empty, required | laptop, launch |
| `FOAM_GPU_CC` | from `nvidia-smi`, else `75` | instance, build and smoke |
| `FOAM_GPU_MEM` | `mem:managed` below cc 80, else `mem:unified,managed` | instance, build |
| `WM_NCOMPPROCS` | `2` | instance, build |
| `FOAM_DIR` | `$HOME/OpenFOAM/OpenFOAM-v2612` | instance, build and smoke |
| `NVCOMPILERS` | `/opt/nvidia/hpc_sdk` | instance, build and smoke |

If you change `FOAM_GPU_MEM` and keep the same `FOAM_GPU_CC`, remove the previous platform directory under the clone before rebuilding. The build tag records the capability, not the memory mode.
