---
name: "synthesis-timing-optimization"
description: "Optimize RTL synthesis for timing, area and routability: RTL coding style, compile options, path groups, retiming, congestion and netlist handoff to layout."
---

# Synthesis Timing Optimization

Use this skill when synthesizing RTL to gates, closing timing during synthesis, choosing compile options, reviewing RTL for synthesis quality, analysing post-synthesis congestion, or preparing the netlist for place and route. Commands follow Synopsys Design Compiler (DC Ultra / Topographical); the techniques transfer to other synthesis tools under different names.

For writing constraints and reading timing reports, use the companion skill `sta-timing-constraints`. For layout, use `physical-design-timing-closure`.

Source basis: Synopsys Design Compiler 1 (2010.12) workshop material.

## 1. Preconditions for good results

1. Good RTL written for synthesis (section 3). The tool cannot fix a poorly coded design; functionally equivalent RTL in different styles gives different results.
2. Complete, accurate, not over-constrained constraints, with all false/multicycle paths declared.
3. Placement-aware synthesis (topographical mode) with real or estimated floorplan instead of wire-load models.
4. Top-down compile when memory and runtime allow.

Compare physical-synthesis results with layout results, not with wire-load-model synthesis.

Recommended two-pass flow for demanding QoR: synthesis with default/estimated floorplan -> design planning in the layout tool -> re-synthesis with the real floorplan -> place and route. Skip the second pass if QoR is not critical.

## 2. Optimisation priority

```
Design rules (max_transition, max_capacitance, max_fanout) > Timing > Power > Area
```

- DRC fixing inserts buffers or resizes cells and may slow critical paths.
- To make delay win over DRC: `compile_ultra -timing` or `set_cost_priority -delay`. Remaining DRCs are fixed in layout.
- `compile_ultra` uses max_area 0 and ignores `set_max_area`; area never hurts timing.
- Do not change library design rules without understanding them: max_cap keeps loads inside the characterised range and limits electromigration; max_transition indirectly limits short-circuit power; max_fanout is vendor defined.

## 3. RTL coding for synthesis

| Do | Avoid | Why |
|---|---|---|
| Put alternative arithmetic inside the same `if`/`case` | compute `Op1=A+B; Op2=C+D` outside and select | resources outside the `if` cannot be shared -> larger area |
| Let the tool decide sharing | force sharing with input muxes and one adder | forced sharing cannot be undone; bad if select->sum is critical |
| Write arithmetic without unnecessary parentheses | parentheses that force operator order | prevents operator reordering for late-arriving signals |
| Think about the hardware a loop implies | put adders/operators inside `for` loops | loops are unrolled; duplicated logic is not removed, only sped up |

Example: priority-interrupt offset. Adding OFFSET inside an 8-iteration loop builds 8 chained adders plus a DONE flag. Rewritten: scan from lowest to highest priority so later `if`s override, select `TEMP_OFFSET` in the loop, add once after the loop. Same function, 7 fewer adders, faster.

**Pipelines**

- Put each pipeline in its own sub-block so register retiming can target it.
- Group registers at the inputs or outputs of the pipeline block (plain D flops at outputs; flops with set/reset at inputs) so datapath optimisation sees all the logic.
- If the RTL cannot be written that way, use adaptive retiming instead.

**Partitioning**

- A poorly partitioned block has data inputs not driven directly by registers or unregistered data outputs; hierarchy boundaries through combinational logic block optimisation.
- Avoid glue logic at the top level; merge it into a neighbouring block:

```tcl
set GLUE_CELLS [get_cells * -filter "is_hierarchical == false"]
group -design ALU_NEW -cell_name I_ALU_NEW "$GLUE_CELLS I_ALU"
ungroup -start_level 2 I_ALU_NEW
```

- Large, balanced blocks with registered outputs are most efficient and easiest to constrain.

**Structures that cause routing congestion**: huge lookup tables coded as `case`, large mux trees (many selects, wide buses, many high-fanout nets), large sum-of-products (ROMs).

## 4. What compile_ultra does by default

- Three optimisation levels: architectural (resource sharing, implementation selection, operator reordering, common sub-expressions) -> logic (structuring) -> gate (mapping, DRC fixing).
- High map effort with Critical Path Resynthesis: cones around stubborn violating paths are taken back to logic level and remapped iteratively.
- Datapath generation: each arithmetic/relational operator gets the smallest architecture that meets timing (ripple, carry-select, Kogge-Stone, Sklansky, ...).
- Carry-save-adder trees: as small as ripple adders with roughly one full-adder delay per level; multipliers and adds are merged; subtraction becomes two's-complement addition with free carry-ins.
- Arithmetic expression optimisation: constant folding, common sub-expression sharing, SOP->POS, comparator sharing, constant multipliers as shifts and adds.
- Load splitting and logic duplication on critical high-fanout nets (faster, larger). Combinational duplication is always on; register replication is not (see 5.8).
- Library analysis cache built on first compile (can be pre-built). It is not rebuilt when `dont_use` changes.

## 5. User-controlled optimisations

### 5.1 Boundary optimisation (on by default in compile_ultra)

- Propagates constants, unconnected pins and inversions across hierarchy; improves timing and area.
- May remove, rename or invert block pins (suffix `_BAR`): RTL testbenches that probe internal block pins can break; third-party formal tools may struggle.
- Disable selectively: `set_boundary_optimization <blocks> false`; globally: `-no_boundary`.

### 5.2 Auto-ungrouping (on by default)

- Removes hierarchy of poorly partitioned blocks that have violating I/O paths, and of DesignWare parts.
- Keep a block (verification, pipeline retiming): `set_ungroup <block> false`. Keep DesignWare: `set_app_var compile_ultra_ungroup_dw false`. Disable all: `-no_autoungroup`.
- Ungrouped cells keep the old hierarchical path as part of their name, so origin stays traceable.
- `dont_touch` blocks are neither compiled nor ungrouped.

### 5.3 Test-ready synthesis (`-scan`)

- Maps to scan flops during compile (not stitched), so scan area, larger setup and extra fanout load are modelled early.
- Once `-scan` is used, **every later incremental compile must also use `-scan`**, or scan flops may revert.
- Shift registers are detected automatically; only the first flop becomes a scan flop.

### 5.4 Timing-focused optimisation (`-timing`)

- Extra delay algorithms and iterations; delay gets priority over DRC. Longer runtime.
- Use only for timing-critical designs; otherwise high-effort area optimisation is applied automatically.

### 5.5 Adaptive retiming (`-retime`)

- Moves registers locally around critical paths to reduce WNS; no global balancing; little runtime. May trade a new small violation for better WNS.
- Moved registers are renamed (e.g. `R_##`) and recorded for formal verification.
- Prevent: `set_dont_retime <cells|designs> true` (fixed-position registers, required output registers).

### 5.6 Register (pipeline) retiming (`set_optimize_registers true -design <pipe>`)

- For pure pipelines: moves, splits and merges registers through logic while keeping latency (stage count) and function.
- Phases: datapath optimisation -> min-period retiming (balance stage slack) -> min-area retiming (use positive slack to reduce registers) -> logic optimisation -> adaptive retiming post-pass.
- Retimed registers are renamed (e.g. `<clock>_r_REG#_S#`, S# = stage). Keep registered outputs with `set_dont_retime`.
- Auto-ungroup is disabled for such designs. Adaptive and register retiming can run in the same compile.

### 5.7 User-defined path groups: critical range and weight

Problems with the default single group per clock:
1. Optimisation stops when the worst path cannot improve; near-critical paths are never worked on.
2. If the worst path is a pessimistically constrained I/O path and the tool gives up on it, all accurately constrained reg->reg paths are ignored.

```tcl
group_path -name INPUTS  -from [all_inputs]
group_path -name OUTPUTS -to   [all_outputs]
group_path -name COMBO   -from [all_inputs] -to [all_outputs]
group_path -name CLK -critical_range 0.2 -weight 5     ;# reg->reg
```

- Each group is optimised independently.
- Combinational paths matching `-from` and `-to` land in COMBO; `-from` beats `-to`; result is independent of command order. Clock ports are not startpoints, so no need to remove them.
- **Critical range**: also optimise paths within X of the worst path; reduces TNS even when WNS cannot improve; never improves a sub-critical path at the cost of the critical one. Keep it **at or below 10 % of the clock period** (runtime grows fast).
- **Weight**: cost = negative slack x weight. Use **5** for the most important (reg->reg), **2** for less critical, **1** (default) for estimated I/O. Do not use extreme weights (e.g. 100): the tool may trade 10 ps on reg->reg for 1000 ps on an input path.
- A weight can worsen another group's worst path if total cost drops. A weight alone does not make ignored paths optimised; critical range or a separate group does.
- Multi-clock: one group per clock, critical range = 10 % of that clock's period.

When to add groups:
- Before the first compile: I/O constraints estimated -> separate I/O groups; reg->reg critical range 10 % + weight 5 (2 for less critical). Known important paths -> own group, critical range 0.1 x max delay, weight 2-5.
- Before an incremental compile: important paths violating while less important paths in the same group pass -> separate group, critical range 10 %, weight 5.

### 5.8 Other controls

| Goal | Command |
|---|---|
| Multi-core | `set_host_options -max_cores N` (cores actually available; best gain up to 4) |
| Isolate internal paths from uncertain external loads | `set_isolate_ports -type inverter [all_outputs]` |
| Replicate a register driving large fanout | `set_register_replication -num_copies 3 [get_cells B_reg]` |
| Do not buffer high-fanout nets (reset, scan enable, selects) in synthesis | `set_ideal_network [get_ports Reset]` (+ `set_ideal_latency`, `set_ideal_transition`) |
| Prevent `assign` statements in the netlist | `set_fix_multiple_port_nets -all -buffer_constants` before compile |

Ideal networks propagate through a combinational gate only if all its inputs are ideal, and stop at sequential cells. They get zero delay/transition/RC and `dont_touch`. Remove the ideal attribute in layout so the layout tool buffers them.

## 6. Compile flow and decision procedure

```tcl
set_svf design.svf                                  ;# before reading RTL
# read, link, check_design, constraints, physical constraints / floorplan, check_timing
set_boundary_optimization <blocks> false            ;# only if pins must be preserved
set_ungroup <blocks> false
set_scan_configuration -style multiplexed_flip_flop
set_dont_retime <fixed registers> true
set_optimize_registers true -design <pipelines>
group_path ...                                      ;# if I/O constraints are estimates
set_host_options -max_cores 4
set_fix_multiple_port_nets -all -buffer_constants

compile_ultra -scan -timing -retime [-no_boundary] [-no_autoungroup] [-congestion]
report_constraint -all_violators
report_timing
# Met -> stop. Not met -> continue.

group_path -name CRIT -from <start> -to <end> -critical_range <10% max delay> -weight 5
compile_ultra -scan -timing -retime -incremental
report_constraint -all_violators
# Still large violations -> change constraints or RTL and start over; do not keep tweaking options.
```

Rules:
- Check constraints after every optimisation step; continue only while violations remain.
- Do not spend effort on violations in paths whose constraints are known to be conservative estimates once the real goal (e.g. all reg->reg met) is achieved.

Mapping specs to options (example):

| Spec | Action |
|---|---|
| I/O constraints are conservative estimates; reg->reg must be met | separate I/O groups; clock group weight 5, critical range ~10 % |
| Keep a block's hierarchy for verification | `set_ungroup <block> false` |
| A block is a pure pipeline | `set_optimize_registers true -design <block>` |
| Pipeline output must stay registered | `set_dont_retime <output regs> true` |
| Register positions in a block are fixed | `set_dont_retime <block> true` |
| Registers may move elsewhere | `-retime` |
| Timing critical; DRC must not cause timing violations | `-timing` |
| Scan inserted later | `-scan` |

If a large datapath stage still limits frequency: use the fastest arithmetic implementations, add pipeline stages in RTL, then retime.

## 7. DFT issues that affect results

- The tester must control clocks and async set/reset of every scan flop. Risks: gated clocks, divided clocks, internally generated resets that can fire during shift (flops excluded from chains, coverage lost).
- Run DFT rule checks early and often; use auto-fix or bypass internal resets during scan.
- Flow: `compile_ultra -scan` -> scan spec -> `dft_drc` -> `preview_dft` -> `insert_dft` -> `compile_ultra ... -scan -incremental` -> coverage estimate -> `write_scan_def`.

## 8. Floorplan-aware synthesis and congestion

### 8.1 Physical data and floorplan

- Needed: physical reference libraries, technology file, RC tables (TLU+), layer map, floorplan. Check consistency (`check_library`, `check_tlu_plus_files`).
- Default floorplan when none is given: square core, 60 % utilisation, macros placed with standard cells. Good enough for pass 1; if the real floorplan will differ strongly, specify it before pass 1.
- Utilisation = (standard cell + macro area) / core placement area.
- Relative constraints (`set_utilization`, `set_aspect_ratio`, `set_port_side`) are overridden by exact ones (`set_placement_area`, `set_port_location`, `set_cell_location -fixed`, `create_placement_blockage`, `create_bounds`).
- Load the real floorplan with `read_floorplan` or `extract_physical_constraints <def>`.
- Synthesis does coarse placement only (overlaps, no legalisation); only soft blockages matter.
- Keep these settings identical in synthesis and layout (not in DEF): bounds, relative placement groups, soft keepout channel width, max cell density threshold (forces clumping; useful for pad-limited designs), congestion options, ignored layers.
- Trap: `set_congestion_options -layer M7 -availability` is cumulative and multiplies (0.5 then 0.7 = 35 %).

### 8.2 Congestion analysis

The core is divided into global routing cells (GRC); each edge has a fixed number of tracks. Congestion = more tracks needed than available. Mild local congestion is detoured (slightly more RC); severe congestion causes timing failures or unroutable nets and forces floorplan or RTL iterations.

`report_congestion` example: `Both Dirs: Overflow = 3621 Max = 13 (1 GRCs) GRCs = 2247 (2.73%)`

| Metric | Concern threshold |
|---|---|
| Max overflow on a single GRC edge | around 10 or more -> likely unroutable nets |
| % of GRC edges with overflow | around 2 % or more -> poor routing, SI/timing risk (design dependent) |
| Number of violating GRCs | misleading on its own |
| Overflow / #GRCs | good metric to compare two versions |

Diagnosis on the heat map: congestion around macro edges = floorplan problem; congestion in the standard-cell area = likely RTL structure (list cells in the region to find the module).

Fix order:
1. Floorplan-related first: move macros, add or change blockages, change core size/shape, pad placement, power structure. Small changes -> incremental compile; large changes -> recompile from RTL.
2. Then `compile_ultra -congestion` (routing-friendly topology: fewer wires and crossings, unsharing widely used logic such as address decoders, mux restructuring, AND/OR tree decomposition by pin location).
3. Then increase core size.
4. Last resort: change the RTL.

## 9. Netlist handoff to layout

```tcl
set_fix_multiple_port_nets -all -buffer_constants   ;# before the first compile
compile_ultra ...
set verilogout_no_tri true                          ;# tri -> wire, no assign
change_names -rules verilog -hierarchy              ;# remove special characters
write_scan_def -out top_scan.def                    ;# before writing ddc so ddc contains it
write -f ddc     -hier -out mapped/top.ddc
write -f verilog -hier -out mapped/top.v
write_sdc mapped/top.sdc
```

- Layout tools may not handle `assign` statements (from multiple-port nets, constants, feed-throughs, `tri`) or escaped names like `\bus[7]`.
- Apply `verilogout_no_tri` and `change_names` after all optimisation, just before writing.
- `write_sdc` writes constraints only (drops synthesis directives such as `group_path`, `set_ungroup`, `set_cost_priority`, `set_optimize_registers`) and expands arguments. `write_script` writes everything.
- Scan chain data travels automatically only in the binary database; with a Verilog netlist, give the layout tool the SCANDEF file.

## 10. Formal verification after optimisation

- Retiming, ungrouping and boundary optimisation are recorded in the SVF file (set it before reading RTL). The equivalence checker needs it; without it equivalence may not be provable.
- Accepted guidance only confirms individual transformations; verification can still fail with 100 % accepted guidance, or pass with some rejected.

## 11. Symptom table

| Symptom | Likely cause | Action |
|---|---|---|
| reg->reg slightly violating, not improved | same group as badly violating I/O path; zero critical range | separate I/O groups; critical range <= 10 %, weight 5; incremental |
| many near-critical violations (large TNS) | only worst path optimised | critical range; separate groups |
| buffers from DRC fixing on critical paths | DRC priority above delay | `-timing` / `set_cost_priority -delay` |
| one slow datapath stage | unbalanced pipeline | `-retime`, `set_optimize_registers`, add stages in RTL |
| logic across block boundary not merged | poor partitioning, ungroup/boundary disabled | merge glue logic; allow auto-ungroup/boundary opt where pins need not be kept |
| high-fanout reset/enable ruins timing in synthesis | buffering HFNs with inaccurate wire model | `set_ideal_network`; buffer in layout |
| one register drives a huge fanout on a critical path | single driver | `set_register_replication` |
| good synthesis timing, bad layout timing | wire-load models, no floorplan, settings differ from layout | physical synthesis with real floorplan (pass 2); align settings; placement guidance to layout |
| congestion at macro edges | floorplan | move macros, blockages, core size |
| congestion in standard-cell area | RTL structures, high utilisation | `-congestion`; larger core; change RTL |
| equivalence check fails after retiming/ungroup | missing SVF | `set_svf` before reading RTL |
| netlist has `assign` or escaped names | multiple-port nets, `tri`, special characters | fix-multiple-port-nets before compile; `verilogout_no_tri`; `change_names` |