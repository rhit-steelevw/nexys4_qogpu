# Third-party CPU sources

| Submodule | Pin | Used by |
| --- | --- | --- |
| neorv32/ | v1.13.6 (e25059f2) | Upstream nexys_a7_top / make bit integration |
| neorv32_ada/ | v1.13.9 (f462f142) | Ada IMEM heartbeat and CPU/GPU XBUS firmware targets |

Both come from https://github.com/stnolting/neorv32 under BSD-3-Clause;
retain the upstream LICENSE files. Each build compiles only its selected CPU
checkout into library neorv32. These are separate board-build configurations,
not two CPUs instantiated in one design.

Initialize both pins after cloning:

```powershell
git submodule update --init third_party/neorv32 third_party/neorv32_ada
```

For the Ada firmware targets, scripts/firmware/cpu_sources.tcl substitutes
build/firmware/.../neorv32_imem_image.vhd for the default upstream image package.
Do not compile both image packages. The two pins preserve compatibility with
the independently developed upstream CPU integration and the board-tested Ada
firmware while allowing deliberate version unification later.
