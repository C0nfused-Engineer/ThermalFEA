# ThermalFEA

**Transient 3D thermal finite-element analysis for rocket engine and arcjet thruster hardware, built in MATLAB with a full GUI.**

ThermalFEA takes a STEP model of an engine component, meshes it with Gmsh, lets you assign materials and boundary conditions by clicking on the geometry, and solves the transient heat equation through the wall. Gas-side heating comes from the Bartz correlation, and the tool also models DC arc heat flux, regenerative coolant channels (meshed or analytic), and ambient convection. Results come out as interactive MATLAB figures and animated GIFs.

> **Status:** Complete. This project is finished and not under active development. The expansion ideas at the end of this file are recorded for reference only.

---

## Table of Contents

1. [Features](#features)
2. [Requirements](#requirements)
3. [Installation](#installation)
4. [Quick Start](#quick-start)
5. [The GUI](#the-gui)
6. [Pipeline](#pipeline)
7. [Physics & Numerics](#physics--numerics)
8. [Boundary Conditions](#boundary-conditions)
9. [Caching](#caching)
10. [Materials](#materials)
11. [Project Files & Layout](#project-files--layout)
12. [Source File Reference](#source-file-reference)
13. [Parameter Reference](#parameter-reference)
14. [Troubleshooting & Gotchas](#troubleshooting--gotchas)
15. [Known Limitations](#known-limitations)
16. [Ideas for Expansion](#ideas-for-expansion)
17. [UX Improvement Ideas](#ux-improvement-ideas)
18. [License](#license)

---

## Features

### Geometry & Meshing
- Imports **STEP** geometry and meshes it with **Gmsh**, using the HXT parallel Delaunay 3D mesher on all physical cores.
- Supports **full (360°), half (180°), and quarter (90°) symmetry** models. Geometry is recentred to fit the chosen symmetry, and the nozzle inlet always lands at X = 0.
- **Automatic volume discovery.** Each solid body in the STEP file becomes its own volume, up to 50.
- **Phantom-volume filtering** throws away spurious volumes with fewer than 3% of the total tets.
- **Two-pass node merging** (an exact pass, then a grid-snap tolerance pass) keeps material interfaces conformal. A follow-up degenerate-element check catches cases where the merge tolerance is too aggressive.
- **Three-stage boundary-face extraction**: exterior faces (count-of-1), then interface-leak removal, then a degenerate/zero-area filter.
- Outward normals are computed for every surface face and checked against the owning tet's centroid.
- **Two-level mesh cache.** The `.msh` file skips Gmsh, and the `.mat` file skips everything. Changing `gmsh_max_vol` re-meshes automatically.

### Interactive Setup
- **Volume Setup window.** Click a volume in 3D or pick it from a list, then set:
  - Material (from the solid material library)
  - Initial temperature
  - "Hold at constant temperature" flag
  - Analytic coolant channels (torus-shaped), each with fluid, T_coolant, velocity, diameter, radial and axial position. You get a live 3D preview and a bounds check against the volume extents.
- **Surface Region Classifier.**
  - A BFS flood-fill over face normals splits the surface into contiguous patches. Sharp creases bound the patches, and the threshold angle is adjustable.
  - Click a region, then assign it one of five labels: **Bartz**, **Insulated**, **Coolant**, **Ambient**, or **Arc**.
  - Unlabelled regions default to insulated, which is also the right condition for symmetry planes.

### Physics
- Transient conduction with per-volume material properties.
- **Bartz gas-side convection.** The local area ratio comes from the mesh itself, the Mach number is solved by Newton iteration (subsonic/supersonic split at the throat), and the coefficient includes the adiabatic wall temperature and σ correction.
- **Meshed coolant channels.** h is computed automatically from the labelled channel geometry: hydraulic diameter is extracted from boundary loops, velocity comes from either mdot or V, and the h correlation is applied per connected component.
- **Analytic torus coolant channels** use Gnielinski with a Petukhov friction factor and a Sieder–Tate property-ratio correction. Water wall properties come from NIST polynomial fits covering 280–600 K.
- **Dirichlet (penalty) coolant mode** clamps the wall to T_coolant, which represents the best-case cooling scenario.
- **DC arc heating** as a uniform Neumann flux, set from arc voltage, current, and attachment area.
- **Ambient convection** on outer surfaces.

### Solver
- Backward-Euler implicit time integration.
- Preconditioned Conjugate Gradient (PCG) with an **incomplete Cholesky (ICT)** preconditioner.
- **Jacobi diagonal scaling** before ichol, so the 4+ decade diagonal spread collapses to O(1).
- AMD reordering.
- Automatic ichol retry with escalating diagonal compensation (up to 5 attempts).
- Configurable snapshot interval, so memory scales with what you save rather than with step count.
- Per-step diagnostics: T_max/T_min, net power into the solid, PCG iteration stats, and a coolant-wall audit (mean wall T vs. target, extraction power).

### Post-Processing & Output
- Six plot types: Material Regions, Volumetric Mesh, Surface Regions, Final Temperature, Thermal Response (hottest/coldest point per volume vs. time, with melt and 0.5×-melt reference lines), and a 4-panel Heat Flux snapshot view.
- Area-normalised nodal heat flux in W/m². Nodes off the heated surface are excluded as NaN.
- **Animated GIF export** of temperature and heat flux histories, with a configurable duration.
- Dark-themed plotting throughout.

### Project Management
- Project-based workflow. Each project has its own `cache/` and `output/` folders.
- Save and load `.tfea` project files, which hold all mesh and simulation parameters.
- "Reopen Last" project shortcut.
- Auto-save on window close.
- Runs as a single persistent window. The splash screen and the main workspace share one figure.

### Diagnostics Built In
- Pre-assembly validation catches unassigned materials and degenerate tets.
- NaN detection in K, M, and f.
- A coolant BC audit (hA sum, power budget at T_init) confirms the coolant BC actually assembled.
- Reynolds/Prandtl validity warnings for each correlation.
- A full timestamped run log in the GUI captures stdout from every stage.

---

## Requirements

| Requirement | Notes |
|---|---|
| **MATLAB** | R2022a or newer recommended. The code uses `uifigure`, `uilamp`, and `clim`. |
| **Gmsh** | Any recent 4.x release, downloaded separately from [gmsh.info](https://gmsh.info/#Download). The default path is `resources\gmsh.exe`, and you can change it in Settings. |
| **OS** | Developed on Windows. Several default paths use `\` separators. |
| **Toolboxes** | None required beyond base MATLAB. |

---

## Installation

1. Clone or copy the repository into a folder on your machine.
2. Add the `functions/` folder to the MATLAB path (`addpath('functions')` or **Set Path**). The GUI adds only its own folder to the path, not `functions/`.
3. Download Gmsh from [gmsh.info](https://gmsh.info/#Download) and put `gmsh.exe` in `resources/`, or point the Settings tab at an existing install. Gmsh isn't bundled with this repo.
4. Make sure `resources/` contains at least one solid material `.mat` file and one fluid material `.mat` file (see [Materials](#materials)). The repo doesn't include any, so create them with `add_material`.
5. **Remove any old backup copies of pipeline files from the MATLAB path** (see [Gotchas](#troubleshooting--gotchas)).

---

## Quick Start

```matlab
>> ThermalFEA_GUI
```

1. **Splash screen.** Enter a project name and location, then click **Create Project**. You can also open an existing `.tfea` file.
2. **Settings tab.** Browse to your STEP file. Set the symmetry, max element volume, and region threshold. Click **Apply Settings**.
3. **Simulation tab.** Enter the time integration settings, Bartz chamber conditions, coolant, arc, and ambient parameters. Click **Apply Simulation Params**.
4. **Run tab.** Click **▶ Run Pipeline**.
   - A *Discovered Volumes* figure opens. Inspect it, then press a key in the Command Window to continue.
   - The *Volume Setup* window opens. Assign materials and initial temperatures, add channels if you need them, then click **DONE**.
   - The *Surface Region Labelling* window opens. Click regions and assign BC labels, then click **DONE**.
   - Assembly, factorization, the solve, and post-processing then run automatically.
5. **Results tab.** Open individual plots or export GIFs.

On later runs, every stage whose inputs haven't changed loads from cache, and the interactive windows are skipped.

---

## The GUI

| Tab | Purpose |
|---|---|
| 🏠 **Control** | Project overview with a card for each pipeline stage, status lamps, and quick actions (re-mesh, open volume setup, open classifier, invalidate caches). Also holds Switch Project, Save, and Save As. |
| ⚙ **Settings** | Project folder, STEP path, Gmsh executable, symmetry, mesh size, region threshold, and cache file paths. |
| 🔥 **Simulation** | Time integration, PCG/ichol tuning, ambient convection, DC arc, Bartz gas properties, coolant BC mode and flow, and GIF options. |
| 💾 **Cache** | One row per cache stage showing existence, size, and date. Buttons for Invalidate, Invalidate Downstream, Show Path, and Clear All. |
| ▶ **Run** | 7-stage lamp strip, progress bar, live run log, Run and Abort buttons, and quick-launch for the interactive windows. |
| 📊 **Results** | Six plot cards, Open ALL Plots, and GIF export with an output folder picker. |

---

## Pipeline

```
STEP ──► gmsh_load ──► setup_volumes ──► mesh_classify ──► assemble ──► factorize ──► solve_transient ──► post-process
          (mesh)        (interactive)     (interactive)     (K,M,f)      (ichol)        (BE + PCG)        (flux, faces, GIF)
```

| # | Stage | File | Output |
|---|---|---|---|
| 1 | Mesh | `gmsh_load.m` | Nodes, tets, volumes, surface faces, normals |
| 2 | Volumes | `setup_volumes.m` | Material per element, T_init, analytic channels and their h |
| 3 | Classify | `mesh_classify.m` | Surface regions and BC masks (`inner`, `coolant`, `ambient`, `arc`, `outer`) |
| 4 | Assemble | `assemble.m` | `K_cond`, `M_mass`, `K_conv`, `f_conv` |
| 5 | Factorize | `factorize.m` | `A_sys`, ichol factor `LD`, AMD permutation, Jacobi scale |
| 6 | Solve | `solve_transient.m` | `T_hist`, `q_hist`, `t_hist`, `T_final` |
| 7 | Post | `normalize_flux.m`, `face_average_temp.m` | Face-averaged T, area-normalised flux |

---

## Physics & Numerics

### Governing equation

The solver works on the semi-discrete system

```
M·dT/dt + (K_cond + K_conv)·T = f_conv
```

and advances it with backward Euler:

```
A_sys · T^{n+1} = M · T^n + Δt · f_conv,     A_sys = M + Δt (K_cond + K_conv)
```

- **Elements:** linear 4-node tetrahedra.
- **Conductance:** `Ke = k·V·(G·Gᵀ)` from the constant shape-function gradients.
- **Mass:** lumped, with ρ·c_p·V/4 at each node, which gives a diagonal `M`.
- **Surface BCs:** consistent 3-node triangle Robin matrix `h·A/12·[2 1 1; 1 2 1; 1 1 2]` and load `h·T∞·A/3`.

### Linear solve
1. Form `A_sys` and compute the AMD permutation.
2. Jacobi-scale to unit diagonal: `A_sc = S·A·S`, `S = diag(1/√diag(A))`.
3. Symmetrize and reorder, then run `ichol` (ICT, `droptol`, `diagcomp` shift). If it fails, retry with 10× `diagcomp`.
4. Each step runs PCG in scaled, reordered space, warm-started from the previous solution.

### Bartz correlation
- c\*, throat mass flux G_t, and the throat reference coefficient h₀ come from the chamber conditions.
- The local area ratio is taken from mesh face radii. The chamber section (X < 0.4·X_max) is clamped to R_chamber, and the throat is the minimum radius.
- Local Mach comes from Newton iteration on the area–Mach relation: subsonic upstream of the throat, supersonic downstream.
- The σ correction uses a fixed `T_wall_ref` and the local adiabatic wall temperature.
- `h_g = h₀ · (1/AR)^0.9 · σ`

### Meshed coolant h (`coolant_h_from_mesh.m`)
1. Split the coolant-labelled faces into connected components.
2. For each component, find the boundary edges and chain them into closed loops.
3. Pair the loops. Pass 1 pairs manifold rims by position and perimeter. Pass 2 pairs C-channel ends by perimeter alone.
4. Auto-detect the projection plane (XR, XZ, or XY). Get A from the shoelace formula on the projected polygon and P from the 3D edge lengths, then D_h = 4A/P.
5. Velocity comes from `mdot / (ρ·A_total)`, which is shared by parallel channels, or from a fixed V.
6. Compute Re and Nu, then h for each component.

### Analytic channel h (`dittus_boelter.m`)
This file is named for historical reasons. It actually implements **Gnielinski** with a Petukhov friction factor and an optional **Sieder–Tate** (μ_b/μ_w)^0.14 · (Pr_b/Pr_w)^0.11 wall-property correction.

---

## Boundary Conditions

| Label | Type | Model |
|---|---|---|
| `bartz` | Robin | Gas-side h_g(x) from Bartz, T∞ = T_gas |
| `coolant` | Robin or penalty | Auto h from channel geometry (Robin), or h_penalty = 1e6 W/m²K (Dirichlet mode) |
| `ambient` | Robin | Uniform h_amb, T_amb |
| `arc` | Neumann | Uniform q_arc = 0.5·V·I / A_arc |
| `insulated` | Natural (zero flux) | Default. Also appropriate for symmetry planes. |
| *(analytic torus)* | Robin | Per-channel Gnielinski h applied to interior tet faces inside the torus |

---

## Caching

Each project keeps four stage caches in `<project>/cache/`:

| File | Contents | Hash inputs |
|---|---|---|
| `mesh.mat` | Mesh, volume config, region labels | STEP path, Gmsh exe, max element volume, symmetry |
| `assembly.mat` | K, M, K_conv, f_conv | STEP path, symmetry, and all BC/physics parameters |
| `factorize.mat` | LD, A_sys, perm, scale | Assembly hash, dt, ichol_droptol |
| `results.mat` | T/q history, face data | Factorize hash, t_end, save_every_s |

- The cache manager is `tfea_cache.m`. It uses an MD5 of a deterministic serialisation of the inputs.
- Hashes chain: each downstream stage includes the upstream hash in its own inputs.
- Re-running any stage deletes every cache downstream of it.
- `mesh.msh` and `mesh.geo` sit next to `mesh.mat` as the raw Gmsh cache.

> ⚠ **Hashes only cover parameter values, not code.** After you edit any pipeline `.m` file, invalidate the affected stage manually from the Cache tab.

---

## Materials

Materials are `.mat` files in `resources/`. Each holds a single struct:

| Field | Units | Notes |
|---|---|---|
| `name` | — | Display name |
| `k` | W/m·K | Thermal conductivity |
| `rho` | kg/m³ | Density |
| `cp` | J/kg·K | Specific heat |
| `isFluid` | logical | `true` → shows up in the coolant dropdowns |
| `mu` | Pa·s | Fluids only |
| `Pr` | — | Fluids only. Should equal μ·c_p/k. |

To add one:

```matlab
add_material("Copper_C101", 391, 8940, 385, false, 0, 0);
add_material("Water",       0.61, 997, 4181, true, 8.9e-4, 6.1);
```

In the Simulation tab, `coolant_fluid` is an **index** into the loaded material list, which follows `dir()` order.

---

## Project Files & Layout

```
ThermalFEA/
├── ThermalFEA_GUI.m          # Entry point
├── LICENSE
├── functions/                # Pipeline functions (see below)
├── resources/
│   ├── gmsh.exe              # Downloaded separately, not tracked
│   └── <material>.mat ...
├── projects/                 # Default location for new projects
│   └── <project_name>/
│       ├── cache/            # mesh.mat/.msh/.geo, assembly.mat, factorize.mat, results.mat
│       ├── output/           # GIFs and saved figures
│       └── *.tfea            # Saved project file(s)
└── last_project.tfea         # "Reopen Last" pointer
```

A `.tfea` file is a MAT-file containing `meshparams`, `simparams`, `project_path`, and `project_dir`.

---

## Source File Reference

Everything except `ThermalFEA_GUI.m` lives in `functions/`.

| File | Role |
|---|---|
| `ThermalFEA_GUI.m` | GUI, project management, pipeline orchestration, run log, defaults |
| `tfea_cache.m` | Hash-aware per-stage cache manager |
| `gmsh_load.m` | STEP → Gmsh → parsed and cleaned tet mesh with volumes and surface faces |
| `setup_volumes.m` | Interactive material, T_init, and analytic-channel assignment |
| `mesh_classify.m` | Flood-fill surface region detection and interactive BC labelling |
| `assemble.m` | Conduction, mass, and all convective/flux BC assembly |
| `factorize.m` | System matrix, Jacobi scaling, AMD, ichol with retry |
| `solve_transient.m` | Backward-Euler PCG time loop with diagnostics |
| `bartz.m` | Bartz gas-side h_g with mesh-derived area ratio |
| `not_bartz.m` | Placeholder radial h model (h ∝ 1/r) for testing |
| `coolant_h_from_mesh.m` | Geometry-derived h for labelled coolant surfaces |
| `dittus_boelter.m` | Gnielinski + Sieder–Tate h for analytic torus channels, plus water property fits |
| `normalize_flux.m` | Nodal flux → W/m² via tributary area |
| `face_average_temp.m` | Nodal → face-averaged values |
| `plot_results.m` | All result and geometry figures |
| `generate_gif.m` | Animated GIF writer |
| `add_material.m` | Helper to create material files |

---

## Parameter Reference

### Mesh (`meshparams`)
| Field | Default | Description |
|---|---|---|
| `step_path` | `''` | STEP geometry file |
| `gmsh_exe` | `resources\gmsh.exe` | Gmsh executable |
| `gmsh_max_vol` | `0.1` mm³ | Target max tet volume |
| `region_thresh` | `30`° | Normal-angle cutoff for region flood-fill |
| `symmetry` | `quarter` | `full` / `half` / `quarter` |

### Simulation (`simparams`)
| Field | Default | Description |
|---|---|---|
| `t_end` | 180 s | Simulated duration |
| `dt` | 1.0 s | Time step |
| `save_every_s` | 1.0 s | Snapshot interval |
| `pcg_tol` / `pcg_maxit` | 1e-4 / 50 | PCG controls |
| `ichol_droptol` | 1e-4 | Preconditioner fill control |
| `D_t`, `r_t` | 7.62 mm, 8.71 mm | Throat diameter, throat radius of curvature |
| `p_c`, `T_c`, `T_gas` | 3.8e5 Pa, 4105 K, 4105 K | Chamber conditions |
| `M_mol`, `gamma`, `mu`, `Pr`, `cp_g` | 0.022, 1.2, 8e-5, 0.5, 3247.7 | Gas properties |
| `T_wall_ref` | 300 K | Wall temperature used in Bartz σ |
| `h_amb`, `T_amb` | 10 W/m²K, 293 K | Ambient convection (h = 0 turns it off) |
| `v_arc`, `I_arc`, arc area | 165 V, 200 A, 7.87e-4 m² | DC arc |
| `coolant_bc` | `robin` | `robin` or `dirichlet` |
| `mdot_coolant`, `T_coolant` | 2 kg/s, 300 K | Coolant flow |
| `coolant_fluid` | 5 | Material index of the coolant |
| `gif_generate`, `gif_length` | false, 15 s | GIF options |

---

## Troubleshooting & Gotchas

- **Results look wrong after a code change.** Caches hash parameter values only, not code. Invalidate the affected stage and everything downstream.
- **Unexpected behaviour or "my fix didn't work".** Check for **MATLAB path shadowing**. An old backup copy of a pipeline file on the path will silently override the real one. Run `which -all assemble` (and so on) to see which file is executing.
- **PCG flag ≠ 0, or the whole domain collapses to T_coolant.** The penalty h is too large for the preconditioner. Keep h_penalty between 1e6 and 1e9 W/m²K, or loosen `ichol_droptol` to 1e-6.
- **Too hot even in Dirichlet mode.** Dirichlet mode is the best possible cooling, so the problem is on the heat-input side: check Bartz inputs (especially `p_c`, since h_g ∝ p_c^0.8), arc flux, or T_coolant.
- **Prandtl warnings.** Check that the fluid material's `Pr` matches μ·c_p/k. A stale or transposed value in a resource file has caused this before.
- **Interactive windows never return.** Interactive stages have to be run with `diary` capture, not `evalc`, because `evalc` suppresses figures and `waitfor` never resolves.
- **Interface faces show up as exterior surfaces.** Raise `merge_tol` in `gmsh_load.m`. If degenerate elements are reported instead, lower it.
- **Channel found no faces.** The analytic torus doesn't intersect the volume. Check x_c, R_c, and D_c against the volume extents shown in the status bar.
- **Slot or rectangular coolant channels.** Cross-section extraction is most reliable for round channels. Make sure every wetted wall of a slot is labelled `coolant`, not just one wall.

---

## Known Limitations

- Material properties are constant. They don't depend on temperature.
- There is no radiation BC.
- The arc flux is uniform over the labelled area, with a fixed 50% efficiency built into `q_arc`.
- `T_wall_ref` in Bartz is a fixed user estimate. It isn't coupled to the computed wall temperature.
- Coolant bulk temperature is constant along the channel, so the coolant heat-up isn't tracked.
- The **Steady** solver option appears in the UI, but the solve is always transient. To get steady state, run long enough to settle.
- The **"Hold at constant temperature"** volume flag is stored but isn't applied as a constraint in the solve.
- The Cache tab's hash-validity lamp is a placeholder and stays grey.
- Abort takes effect only *between* stages, not mid-solve.
- The Discovered Volumes confirmation uses `pause`, so you have to press a key in the Command Window.
- Mesh confirmation and plots use classic `figure` windows, not `uifigure`.
- Default paths assume Windows.
- The thermal-response reference lines are hard-coded for steel and copper.

---

## Ideas for Expansion

*(For reference only. There are no plans to implement these.)*

### Physics
- **Gaussian arc flux model.** Replace uniform `q_arc` with a radial Gaussian parameterised by `P_arc = V·I·η` and `σ_arc`. Turn `not_bartz.m` into an `arc_flux.m` with the same interface as `bartz.m`, and handle arc attachment geometry.
- **Temperature-dependent properties** k(T), c_p(T), solved by Picard iteration or by re-assembling every N steps.
- **Bartz–wall coupling.** Update σ from the computed wall temperature each step, or iterate to convergence.
- **Coolant energy balance.** March bulk coolant temperature along the channel using the absorbed heat.
- **Radiation BC** (εσT⁴) for external surfaces and radiatively cooled nozzle extensions.
- **Use Gnielinski + Sieder–Tate in the meshed coolant path too**, so both coolant models use the same correlation.
- **Film cooling or ablative liners** as additional BC types.
- **Contact resistance** between volumes at material interfaces.
- **Thermal stress post-processing.** Export the temperature field to a structural solver, or add a linear thermoelastic step.
- **True steady-state solve** (`(K_cond + K_conv)·T = f`) to back the Steady option in the UI.
- **Honor the constant-temperature flag** as a Dirichlet or penalty constraint on that volume's nodes.
- **Time-varying BCs** for startup and shutdown transients, pulsed arcs, and throttling profiles.

### Numerics & Performance
- Vectorise the element loop in `assemble.m`.
- Replace the O(n²) adjacency builds in `connected_components` and loop chaining with sparse-graph or `graph`/`conncomp` methods.
- Adaptive time stepping driven by the temperature change per step.
- Crank–Nicolson or BDF2 for higher-order time accuracy.
- Quadratic (10-node) tetrahedra.
- Mesh refinement controls near the throat and coolant walls (Gmsh size fields).
- Include a code-version stamp, such as a file hash of the pipeline `.m` files, in the cache hashes so code edits invalidate automatically.
- Merge the per-function legacy caches in `assemble.m`, `factorize.m`, and `gmsh_load.m` into the single `tfea_cache` system.

### Workflow & Integration
- A headless or batch mode (`run_thermalfea(project.tfea)`) for scripted parameter sweeps.
- Parametric studies: sweep p_c, mdot, or wall thickness and collect peak temperatures.
- Export to VTK or ParaView.
- Probe points: user-placed thermocouple locations with T(t) export to CSV, for test-data comparison.
- Import test data and overlay it on the thermal response plots for validation.
- An automatic run report (PDF or HTML) with inputs, plots, and peak values.
- Material library editor and an import path from MatWeb- or NIST-style tables.
- Cross-platform path handling (`fullfile` everywhere, Linux and macOS Gmsh detection).
- Unit tests against analytic solutions: 1D slab, cylinder wall, lumped capacitance.

---

## UX Improvement Ideas

*(For reference only.)*

### Setup Flow
- Replace the `pause`-based volume confirmation with an in-window **Confirm** button.
- Move Volume Setup and Region Classifier into `uifigure` panels or tabs inside the main window instead of separate pop-up figures.
- Use a **dropdown of fluid names** for `coolant_fluid` instead of a numeric index.
- Add **multi-select** in the region classifier (shift-click, or box-select to label several regions at once).
- Add **undo and reset** in the region classifier.
- Show **region area and centroid** in the classifier list, so similar-looking regions can be told apart.
- Add an **"auto-suggest labels"** button (for example, smallest-radius internal surfaces → Bartz).
- Add **edit and delete for any channel**, not just the last one, in Volume Setup.
- Offer a **"same as previous volume"** shortcut for repetitive material setup.

### Feedback & Validation
- Implement the **hash-validity lamp** on the Cache tab so you can see stale vs. valid at a glance, without running.
- Run **input validation before Run**: missing STEP file, Gmsh not found, no Bartz faces labelled, dt larger than t_end, and similar checks.
- Show **live plots during the solve** (T_max vs. time, PCG iterations) in the Run tab.
- Allow **mid-solve abort** by checking the abort flag inside the time loop.
- Add an **ETA and elapsed time** to the progress bar.
- **Colour-code log lines**: warnings in yellow, errors in red.
- Add a **pre-run power budget summary** (heat in from Bartz, arc, and coolant) in the GUI.
- Add **tooltips** on every Simulation field with units, typical ranges, and which cache stage it invalidates.
- Flag **which caches a parameter change will invalidate** before you apply it.

### Results
- **Reload results from cache** when a project opens, so plots are available without re-running.
- Embed plots **inside the Results tab** (`uiaxes`) instead of in separate windows.
- Add a **time slider** for scrubbing through the temperature and flux history interactively.
- Add **section cuts and slice planes** to look inside the wall.
- Add a **click-to-probe** temperature readout on the 3D plots.
- Make the **material reference lines configurable** (read melt temperature from the material file).
- Export to **MP4** in addition to GIF, and choose the colormap and view angle for exports.
- Show a **min/max/peak-location summary table** after each run.

### Project Management
- Keep a **recent projects list** (several entries, not just the last one).
- Add an **unsaved-changes indicator** in the title bar.
- Support **multiple named runs per project**, so you can compare parameter sets side by side.
- Add **Duplicate Project** for branching a design study.
- Add a **dark/light theme** toggle.

---

## License

MIT. See [LICENSE](LICENSE).
