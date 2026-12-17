# Cavity smoke case

Original lid-driven cavity for `./scripts/smoke-test.sh`. It is not a copy of the OpenFOAM tutorial.

- 16×16×1 cells, unit square, thickness 0.1
- `nu` 0.01, lid velocity `(1 0 0)`
- `icoFoam` from t = 0 to t = 0.05, `deltaT` 0.005

The smoke script copies this directory to a temp folder before `blockMesh`. Mesh and time directories are gitignored, and `0/` stays tracked.
