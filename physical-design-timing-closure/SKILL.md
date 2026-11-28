---
name: "physical-design-timing-closure"
description: "Run and debug the place-and-route flow for timing closure: data setup, floorplan and power grid, placement, CTS, hold fixing, routing and chip finishing."
---

# Physical Design and Timing Closure

Use this skill when taking a synthesized netlist through layout: library/data setup, floorplanning and power network, placement, clock tree synthesis, hold fixing, routing, and chip finishing before GDSII. Commands follow Synopsys IC Compiler (Milkyway, Zroute); the steps, order and checks transfer to other place-and-route tools.

For constraints and timing reports use `sta-timing-constraints`; for synthesis-side optimisation use `synthesis-timing-optimization`.

Source basis: Synopsys IC Compiler 1 (2010.03-SP2) workshop labs.

## 0. General rules

- Variables are **not saved with the design cell**. In every new session re-apply TLU+ files and the optimisation-control script (or put them in the start-up file).
- Save the design after every stage (`save_mw_cel -as <stage>`) so you can return to it.
- Before moving to the next stage, the design must be clean: no timing/logical DRC violations (`report_constraint -all`), and after routing no physical DRC/LVS errors.
- Use slow (max) libraries for setup and fast (min) libraries for hold: `set_min_library <max>.db -min_version <min>.db`; confirm with `list_libs`.

## 1. Data setup

```tcl
create_mw_lib -technology $tech_file -mw_reference_library "$ref/sc $ref/io $ref/ram" \
              -bus_naming_style {[%d]} -open $mw_lib
import_designs $netlist -format verilog -top $top     ;# or ddc (carries constraints and SCANDEF)
set_tlu_plus_files -max_tluplus $tlup_max -min_tluplus $tlup_min -tech2itf_map $tlup_map
check_library
check_tlu_plus_files
list_libs
derive_pg_connection -power_net VDD -power_pin VDD -ground_net VSS -ground_pin VSS
derive_pg_connection -power_net VDD -ground_net VSS -tie
check_mv_design -power_nets                           ;# no unconnected P/G pins
read_sdc $sdc
```

Constraint checks after `read_sdc`:

| Command | Expect |
|---|---|
| `check_timing` | no warnings or errors |
| `report_timing_requirements` | know which false/multicycle paths exist and where |
| `report_disable_timing` | disabled arcs? confirm with synthesis team |
| `report_case_analysis` | design in the intended mode (functional vs test) |
| `report_clock`, `report_clock -skew` | clocks NOT propagated before CTS; skew/latency/transition modelled |

Then:
- Zero-interconnect sanity check: `set_zero_interconnect_delay_mode true; report_timing; set_zero_interconnect_delay_mode false`. Slack should be positive or slightly negative (~1 %); big violations mean the netlist or constraints are not ready.
- Remove ideal networks used during synthesis so high-fanout nets get buffered: `remove_ideal_network [get_ports scan_en]`.
- `check_library` warnings about physical-only cells (feed-through, power pads, taps) are usually harmless; missing standard cells, macros or I/O pads must be fixed.

## 2. Design planning: floorplan and power network

1. Create physical-only cells (power pads, corner cells) and constrain pad locations. Pads with offsets are placed first; the rest are spread evenly.
2. Initialise the floorplan: core utilisation and core-to-I/O spacing.
3. Insert pad fillers listing the **largest fillers first** (otherwise a 1000 um gap is filled with hundreds of tiny cells). Make logical P/G connections; create pad power rings.
4. **Hand-place macros connected directly to I/O pads** (e.g. a PLL near its clock pad); align to core edges, rotate/mirror to shorten wires; **fix** them (`set_dont_touch_placement`).
5. Virtual-flat placement: `set_fp_placement_strategy -sliver_size 10` (no cells in channels narrower than 10 um); `create_fp_placement -timing_driven -no_hierarchy_gravity` for flat layouts.
6. Macro constraints: near chip edges, group similar macros, restrict orientations; **hard keepout (~10 um) around macros** for power rings and to avoid congestion/DRCs. Re-run placement and check congestion; then fix all macros.
7. Power rings around macro groups, then Power Network Synthesis: target IR drop **10 % of supply at maximum voltage** (e.g. 1.32 V for a 1.2 V process), power budget from the spec. Experiment with targets, then commit (`commit_fp_rail`). VSS inherits VDD strap count/width, so its IR drop may differ.
8. Connect macro power pins (`preroute_instances`) and standard-cell rails (`preroute_standard_cells -fill_empty_rows -remove_floating_pieces`). Re-analyse IR drop; it is lower than the synthesis estimate because rails add parallel paths.
9. Prevent cells under power straps: `set_pnet_options -complete "<strap layers>"`. Legalising alone moves many cells and creates **severe congestion**; re-run placement instead.
10. **Run real global routing before judging timing** (`route_zrt_global`). Without it timing uses virtual (orthogonal) routes with no layer/congestion data and correlates poorly. Fix with `optimize_fp_timing -fix_design_rule`.
11. Remove standard cells and write the floorplan DEF for re-synthesis and for the final layout run. `set_pnet_options` is **not** stored in DEF; re-apply it.

A pad-limited design has its die size set by pad count, not by logic area (sparse core).

## 3. Placement

Pre-placement:
- Re-fix all macros (guards against a last-minute unfixed move): `set_dont_touch_placement [all_macro_cells]`.
- `report_ignored_layers` (no unintended ignored layers), `report_pnet_options`.
- Keepouts: hard keepout distance around macros (never violated, e.g. 5 um); soft keepout channel width (coarse placement only, e.g. 15 um).
- **Apply clock non-default routing rules before placement**; they consume routing resources and affect congestion.
- `check_physical_design -stage pre_place_opt`, `check_physical_constraints`.
- Load SCANDEF if the netlist came in as Verilog (`read_def <scandef>`; `report_scan_chain` must not be empty) so scan chains can be reordered.
- Power: prefer simulation SAIF; otherwise annotate toggle rates. Leakage optimisation works even without multi-Vt (downsizing, buffer removal). Enable low-power placement if needed.

Run and analyse:

```tcl
place_opt -area_recovery -optimize_dft -power [-congestion]
report_congestion -grc_based -by_layer -routing_stage global -search_repair
report_design -physical          ;# utilisation, overflow
report_qor
report_power
psynopt -area_recovery -power    ;# incremental optimisation if needed
```

- `-search_repair` gives a more accurate congestion map. Scattered small overflow is usually acceptable; concentrated overflow is not.
- `place_opt` fixes **setup only**; hold is handled after CTS.

## 4. Clock tree synthesis

Preparation:
- Inspect: `report_clock -skew -attributes`, `report_clock_tree -summary`. Many hold violations before CTS are normal.
- CTS balances skew only to **stop pins** (sequential clock pins by default). Mux select pins are implicit exclude pins; if they must be balanced (e.g. DDR interfaces where the clock drives mux selects to output pads), declare them:

```tcl
set_clock_tree_exceptions -stop_pins {<mux_instances>/S}
set_clock_tree_options -target_skew 0.1          ;# zero skew is rarely needed; relaxing speeds CTS
set_clock_uncertainty 0.1 [all_clocks]           ;# jitter/margin only - change BEFORE post-CTS optimisation
set_clock_tree_references -references {<buffers with balanced rise/fall>}
define_routing_rule CLK_2X -spacings {M3 0.42 M4 0.63 M5 0.82}
set_clock_tree_options -routing_rule CLK_2X -layer_list {M3 M5} -use_default_routing_for_sinks 1
check_physical_design -stage pre_clock_opt
check_clock_tree
set_delay_calculation -clock_arnoldi             ;# more accurate than Elmore for clock nets
```

- Specify buffer lists for all CTS phases (DRC buffering, sizing, delay insertion).
- If uncertainty still contains estimated skew during post-CTS optimisation, skew is counted twice.
- A warning that a generated clock cannot be traced to its master can be intentional when a stop pin breaks the path.

Run:

```tcl
clock_opt -only_cts -no_clock_route
report_clock_tree -summary            ;# global skew (what CTS optimises)
report_clock_timing -type skew        ;# local skew between related flops, includes derating
set_fix_hold [all_clocks]             ;# without this, hold is NOT fixed
set physopt_area_critical_range 0.2   ;# keep margin during area recovery for crosstalk later
extract_rc
clock_opt -only_psyn -area_recovery -optimize_dft -no_clock_route
route_zrt_group -all_clock_nets -reuse_existing_global_route true
```

- After CTS clocks become **propagated**: real latency replaces the ideal SDC values.
- Global skew = max minus min insertion delay in the domain, even for unrelated flops, without derating. Local skew = between flops sharing a path, with derating; it reflects real worst-case skew.
- Hold fixing adds buffers, so area rises slightly; area recovery limits it.
- Area recovery downsizes cells on paths with positive slack until slack reaches 0; an area critical range preserves margin for routing-stage crosstalk.

## 5. Routing

Pre-route checks:

```tcl
list_libs                                 ;# every max library has a min version
report_constraint -all
all_ideal_nets                            ;# must be empty
all_high_fanout -nets -threshold 501      ;# no unbuffered high-fanout nets
report_preferred_routing_direction
report_tlu_plus_files
check_legality
verify_pg_nets                            ;# typical bug: cells added after rail creation -> open VDD
preroute_standard_cells -remove_floating_pieces   ;# fix, then verify again
```

Route:

```tcl
set_route_zrt_common_options -post_detail_route_redundant_via_insertion medium
set_route_zrt_detail_options -optimize_wire_via_effort_level medium
route_opt -initial_route_only
# check: report_clock_tree -summary, report_clock_timing -type skew, report_qor, report_constraint -all
route_opt -skip_initial_route -power      ;# post-route optimisation without ripping up
derive_pg_connection ...                  ;# refresh logical P/G connections
verify_zrt_route
verify_lvs
report_design_physical -route             ;# double-via rate (~90 % is good)
```

- Concurrent redundant via insertion keeps double vias up to date after every routing change (ECO, incremental).
- `route_opt` uses its own timing-driven mode even if global/track/detail options report false; setting `-timing_driven false` explicitly in all three really disables it.
- Remaining timing/logical DRC: `psynopt` with a focused mode (`-only_design_rule`, `-in_place_size_only`, `-size_only`). Remaining physical DRC: `route_zrt_detail -incremental true`.

## 6. Chip finishing (order matters)

Needed at 90 nm and below, critical at 65 nm and below. Verify DRC, LVS and constraints between steps.

1. **Critical area reduction** (yield loss from particles): `report_critical_area -fault_type short` -> `spread_zrt_wires`; `-fault_type open` -> `widen_zrt_wires`. Save before/after reports (the heat-map file is overwritten).
2. **Antenna**: load antenna rules, `verify_zrt_route`, `set_route_zrt_detail_options -insert_diodes_during_routing true`, `route_zrt_detail -incremental true`. Inserted diodes touch the rails, so LVS reports VDD/VSS shorts until `derive_pg_connection` is run.
3. **Standard-cell fillers** (rail and well continuity): after all routing, before metal fill. Insert **fillers with metal first, then without metal**. Metal fillers that would cause DRC are deleted automatically.
4. **Redundant vias** (optional if done during routing). High effort raises the rate but adds jogs, which are bad for lithography at advanced nodes.
5. **Metal fill** for density rules near the very end: it consumes most remaining routing resources, so do it after all routing, optimisation and antenna fixing. Use the signoff verification tool for final fill when available (`insert_metal_filler -routing_space 2 -timing_driven` in-tool).
6. Final `derive_pg_connection` for all added cells; `verify_zrt_route`, `verify_lvs`, `report_constraint -all_violators`; `write_stream` to GDSII/OASIS.

## 7. Symptom table

| Symptom | Likely cause | Action |
|---|---|---|
| big violations in zero-interconnect check | netlist/constraints not ready | go back to synthesis/constraints |
| congestion after blocking cells under straps | legalisation moved too many cells | re-run placement |
| congestion at macro edges / narrow channels | floorplan | move macros, keepouts, sliver size, blockages |
| optimistic pre-route timing, worse after routing | virtual-route timing, crosstalk | global route before judging; area critical range; `route_opt` |
| many hold violations after CTS | hold fixing not enabled | `set_fix_hold [all_clocks]` then post-CTS optimisation |
| skew looks worse after CTS than expected | uncertainty still includes estimated skew | reduce uncertainty to jitter/margin before post-CTS opt |
| two skew reports disagree | global vs local skew, derating | evaluate with local skew report |
| scan chains not reordered | SCANDEF not loaded with Verilog netlist | `read_def <scandef>` |
| `verify_pg_nets` opens on standard cells | cells inserted after rails were built | `preroute_standard_cells`, verify again |
| LVS VDD/VSS shorts after diode/filler insertion | P/G pins of new cells not logically connected | `derive_pg_connection` |
| settings lost in new session | variables not stored with the cell | re-source setup and optimisation-control scripts |

## 8. Checklist

- [ ] Setup: TLU+ max/min, `check_library`, P/G connections, SDC loaded, constraint checks clean, zero-interconnect check, ideal networks removed.
- [ ] Floorplan: pads and fillers (large first), I/O-connected macros placed and fixed, macro keepouts, power grid at 10 % IR target at max voltage, rails connected, no cells under straps (re-place), real global route before timing.
- [ ] Placement: macros fixed, clock NDR applied, SCANDEF loaded, `place_opt` with area/DFT/power options, congestion checked with search-repair.
- [ ] CTS: stop pins where needed, sensible target skew, uncertainty reduced, balanced CTS buffers, NDR, `set_fix_hold`, area critical range, local skew checked, clocks routed.
- [ ] Routing: no ideal nets or unbuffered HFNs, legal placement, P/G verified, concurrent redundant vias, two-step `route_opt`, DRC and LVS clean.
- [ ] Finishing: critical area -> antenna diodes (+ P/G connect) -> fillers (metal then no-metal) -> redundant vias -> metal fill -> final DRC/LVS/timing -> GDSII.