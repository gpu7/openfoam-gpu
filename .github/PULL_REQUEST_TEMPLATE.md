## Summary

<!-- What does this PR change and why? -->

## Security checklist

- [ ] No secrets, tokens, private keys, or `.env` files committed
- [ ] No OpenFOAM source, `upstream/`, or `worktrees/` committed
- [ ] No solver output (`processor*/`, `polyMesh/`, time directories, `log.*`)
- [ ] The v2612 image pin is unchanged, or the PR explains a deliberate override

## Test plan

- [ ] `shellcheck scripts/*.sh`
- [ ] `bash -n scripts/*.sh`
- [ ] Docker smoke (`./scripts/smoke-test.sh`) when `opencfd/openfoam-dev:2612` is on Docker Hub. CI does not pull that image.
