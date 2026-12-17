# syntax=docker/dockerfile:1
# Local CPU image for Apple Silicon. No CUDA and no Nvidia base image.
#
# opencfd/openfoam-dev is the official development image (runtime plus
# compilers). Recent tags publish linux/amd64 and linux/arm64. On a Mac M1,
# Docker Desktop selects linux/arm64 from that index. Do not set --platform
# here; scripts/smoke-test.sh passes linux/arm64 when the host is arm64.
#
# Pin checked 2026-12-17: tag 2612 was not on Docker Hub yet.
# See docs/local-mac.md.

ARG OPENFOAM_IMAGE=opencfd/openfoam-dev:2612
FROM ${OPENFOAM_IMAGE}

LABEL org.opencontainers.image.title="openfoam-gpu" \
      org.opencontainers.image.description="OpenFOAM v2612 local CPU image for Mac Apple Silicon. No GPU stack." \
      org.opencontainers.image.source="https://github.com/gpu7/openfoam-gpu" \
      org.opencontainers.image.licenses="MIT"

# Upstream entrypoint is /openfoam/run. It sources the OpenFOAM environment
# and execs the given command. Do not replace it.
WORKDIR /work
