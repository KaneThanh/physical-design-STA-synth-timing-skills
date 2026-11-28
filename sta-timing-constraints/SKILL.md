---
name: "sta-timing-constraints"
description: "Write, check and debug SDC timing constraints and read timing reports for digital IC designs (clocks, I/O delays, environment, multi-clock, false/multicycle paths)."
---

# STA Timing Constraints and Timing Report Analysis

Use this skill when writing or reviewing an SDC file, setting up static timing analysis (STA), or diagnosing timing violations from a timing report. Command syntax follows Synopsys Design Compiler / PrimeTime / IC Compiler (SDC + Tcl). The principles are tool-independent and apply to any SDC-based STA tool; check exact option names against the tool in use.

Source basis: Synopsys Design Compiler 1 (2010.12) and IC Compiler 1 (2010.03) workshop material.

## 1. STA fundamentals

- STA does three things: split the design into timing paths, compute each path delay, compare against required times.
- **Startpoints**: input ports, clock pins of registers. **Endpoints**: output ports, any input pin of a sequential cell except the clock pin (D, set, reset, enable).
- Four path types: input->reg, reg->reg, reg->output, input->output (pure combinational).
- Each path is analysed for rising and falling data. Paths through non-unate arcs (XOR, XNOR, MUX select->out) are analysed 4 times.
- By default each path belongs to the path group named after its **capture clock** (for output paths: the clock in `set_output_delay -clock`). The default report shows one worst path per group.
- Before CTS the clock network is **ideal**: zero transition, skew and insertion delay, no buffering. Synthesis never builds clock trees, so skew, latency and transition must be modelled in constraints.

### Allowed delay for internal logic (single-cycle setup)

| Path | Maximum internal delay |
|---|---|
| reg->reg | T - Tsetup - Tuncertainty |
| input->reg | T - input_delay - Tuncertainty - Tsetup |
| reg->output | T - Tuncertainty - output_delay |
| input->output | T - Tuncertainty - input_delay - output_delay |

- `set_input_delay`: latest arrival at the port, measured **after** the external launch edge.
- `set_output_delay`: time the external logic needs (logic + setup), measured **before** the capture edge.
- Rule: you specify how much time the outside world uses; the tool computes what is left for the inside.

## 2. Writing the SDC: procedure

1. Start the file with `reset_design` (only one `reset_design` even if several constraint files are sourced).
2. Confirm the library time unit (`report_lib`, attribute `time_unit_name`); it may be 1 ns, 10 ps or 1 ps.
3. Define clocks.
4. Define generated clocks and virtual clocks.
5. Define input/output delays.
6. Define the environment (driving cells, loads, operating conditions).
7. Define exceptions (clock groups, false paths, multicycle paths).
8. Verify (section 6).

### 2.1 Clocks

```tcl
create_clock -period 2 -name MCLK [get_ports clk]
set_clock_uncertainty -setup 0.14 [get_clocks MCLK]
set_clock_uncertainty -hold  0.05 [get_clocks MCLK]
set_clock_latency -source -max 0.3 [get_clocks MCLK]   ;# clock origin -> port
set_clock_latency        -max 0.12 [get_clocks MCLK]   ;# port -> register clock pins (pre-CTS)
set_clock_transition     -max 0.08 [get_clocks MCLK]
```

- Default waveform: rises at 0, 50 % duty. Duty cycle only matters if both edges are used.
- **Never use `-waveform` to create an offset**: in multi-clock designs it can make the tool pick unintended launch/capture edges. Use `-waveform` only for duty cycle or inversion; model offsets with `set_clock_latency -rise/-fall`.
- `set_clock_uncertainty` without `-setup/-hold` applies the same value to both. Split them so setup margin does not penalise hold.
- Inter-clock uncertainty: `set_clock_uncertainty -setup X -from CLK1 -to CLK2`.

**Pre-CTS vs post-CTS clock constraints**

| Item | Pre-CTS (synthesis, placement) | Post-CTS (STA / optimisation) |
|---|---|---|
| Uncertainty | skew + jitter + margin | jitter + margin only |
| Network latency | `set_clock_latency` estimate | `set_propagated_clock` |
| Clock transition | `set_clock_transition` | removed (computed) |
| Source latency | kept | kept |

Forgetting to reduce uncertainty after CTS counts skew twice.

### 2.2 Generated clocks

- `create_clock` does not propagate through sequential cells. Divided clocks need `create_generated_clock`:

```tcl
create_generated_clock -name CLK_DIV2 -divide_by 2 -source [get_ports CLK] [get_pins DIV_reg/Q]
```

- Before synthesis, RTL registers have GTECH names: cell `<signal>_reg`, pins `Q`, `QN`, `clocked_on` (clock), `next_state` (D), `clear`, `preset`.
- Ideal latency of a generated clock is **zero by default** (not inherited from the master). Set source latency = master source latency + delay to the divider output; network latency = divider output to sinks. After CTS these ideal values are replaced by propagated values.
- Prefer generated clocks over `create_clock` on internal pins: `create_clock` ignores the real delay up to that pin when propagated.
- Do not define generated clocks on hierarchical pins; use the leaf driver pin:

```tcl
proc get_driving_pin {pin} {
  return [get_pins -leaf -of [all_connected [get_pins $pin]] -filter {pin_direction =~ *out}]
}
```

### 2.3 Virtual clocks

A clock with a name and period but no source pin (`create_clock -name VCLK -period 2`). Use it to: constrain purely combinational designs; constrain combinational input->output paths separately from sequential paths on the same ports; model external latencies different from the internal clock.

### 2.4 Input and output delays

```tcl
set in_ex_clk [remove_from_collection [all_inputs] [get_ports clk]]
set_input_delay  -max 0.6 -clock MCLK $in_ex_clk
set_output_delay -max 0.8 -clock MCLK [all_outputs]
```

- Exclude clock ports from `all_inputs` (or `remove_input_delay [get_ports clk]`).
- External negative-edge logic: add `-clock_fall`.
- Several external paths on one port: the second command needs `-add_delay`, otherwise it **overwrites** the first. The tool constrains the internal logic by the tighter one.
- Option order is free, but the object list must be last.
- I/O delays inherit the clock latency and uncertainty by default. If external latencies differ:

```tcl
set_input_delay  -max [expr 0.6 + 0.18] -clock Clk -source_latency_included  [all_inputs]
set_output_delay -max [expr 0.8 - 0.07] -clock Clk -network_latency_included [all_outputs]
```

  A larger output delay means data must arrive earlier; to allow later arrival, decrease it.
- Tcl integer division: `[expr 1000/75]` = 13. Use a real operand: `[expr 1000/75.0]`.

### 2.5 Time budgeting when I/O specs are unknown

- Budget conservatively rather than leave paths unconstrained.
- Typical budget: input and output logic each get 40 % of the period (e.g. period 10, input/output delay 6).
- If every block registers its outputs: input delay = slowest clk->Q; output delay = period - fastest clk->Q.
- Always record which I/O numbers are assumptions.

## 3. Environment

Defaults are optimistic: zero load, zero input transition, zero wire RC, no PVT scaling.

```tcl
set_load [expr 30.0/1000] [get_ports B]                       ;# 30 fF if library unit is pF
set_load [expr {[load_of lib/INV1/A]} * 3] [get_ports B]      ;# 3 inverter loads
set_input_transition 0.12 [get_ports A]                       ;# chip level, known slew
set_driving_cell -lib_cell FD1 -pin Qn [get_ports A]          ;# block level, known driver
set_operating_conditions -max <corner_name>
```

- Always name the object type: `set_load` on a **net** replaces computed wire C; on a **port** it adds to it.
- `set_driving_cell` without `-pin` uses the first output pin of the cell.
- `set_driving_cell` also applies the driver's max_capacitance to the port, which may silently override your own `set_max_capacitance`. Use `-no_design_rule` to avoid this.
- For accuracy: the input delay number should be the external delay at **zero load**, and the driving cell should match the real external driver. Otherwise pessimism is built in.
- Extra external load on an input (`set_load` on input port) slows its transition only with `set_driving_cell`, not with `set_input_transition`.
- **Load budgeting** (unknown drivers/loads): weak driving cell on all inputs (`-no_design_rule`), `set_max_capacitance` on inputs (e.g. 10 gate loads), output load = input max cap x number of blocks driven. Alternative: use the largest max_capacitance in the library as output load.
- Do not over-constrain user design rules: DRCs have higher priority than timing and area.
- Wire load models are statistical; modes: `top` (flat layout), `enclosed` (hierarchical layout), `segmented` (not recommended, optimistic). For deep-submicron prefer placement-based RC estimation (topographical mode / physical synthesis).

## 4. Multiple clocks and exceptions

### 4.1 Clock relationships

| Relationship | Command | Timing effect | Crosstalk (SI) effect |
|---|---|---|---|
| Logically exclusive | `set_clock_groups -logically_exclusive -group A -group B` | no paths A<->B | clocks assumed simultaneous -> pessimistic delta delay |
| Physically exclusive | `set_clock_groups -physically_exclusive ...` | no paths A<->B | no interaction -> accurate when clocks never coexist |
| Asynchronous | `set_clock_groups -asynchronous ...` | no paths A<->B | infinite window -> realistic worst case (false paths would be optimistic) |

- One `set_clock_groups` replaces many `set_false_path` commands.
- **Partial exclusivity**: if only some paths are exclusive, use `set_false_path -from CLK1 -through <point> -to CLK2`; declaring the clock pair exclusive also disables legal paths.
- Several clocks muxed onto the same registers: by default one clock per register is chosen arbitrarily. Enable `timing_enable_multiple_clocks_per_reg true` and add clock groups so the worst case is analysed.
- Only the registers after a clock mux are exclusive: create generated clocks (`-divide_by 1`, second one with `-add`) on the mux output and make them physically exclusive.
- `set_case_analysis` restricts analysis to one mode you choose; clock groups/false paths let the tool find the worst case per path.
- Asynchronous domains: the designer must provide synchronisers (2-FF, async FIFO). Constraints only stop the tool from optimising cross-domain paths.
- Check clock interaction: `report_interclock_relation`.

### 4.2 Parallel combinational and sequential paths

When the same ports feed both a register and a pure combinational path, sequential I/O delays can leave negative time for the combinational path. Fix:

```tcl
create_clock -name vclk -period 6
set_input_delay  0 -clock vclk -add_delay $in_ports
set_output_delay 0 -clock vclk -add_delay [all_outputs]
set_clock_groups -logically_exclusive -group clk -group vclk
set_false_path -from [get_clocks clk] -through $in_ports -through [all_outputs] -to [get_clocks clk]
```

### 4.3 Multicycle paths

- Default setup multiplier 1, hold multiplier 0 (hold checked one edge before the setup edge).
- Moving only the setup edge also moves the hold edge, giving an almost impossible hold requirement. **Rule: hold = setup - 1.**

```tcl
set_multicycle_path -setup 6 -from {A_reg[*] B_reg[*]} -to C_reg[*]
set_multicycle_path -hold  5 -from {A_reg[*] B_reg[*]} -to C_reg[*]
```

- Use register cell names before synthesis; if ambiguous use `<reg>/clocked_on` or `<reg>/next_state`.
- Exceptions are pushed down automatically when hierarchy is ungrouped.
- **Invalid exceptions produce no warning.** Always run `report_timing_requirements -ignored`; fix with `reset_path`.

## 5. Constraint file hygiene

- Comments on the same line as a command need `;` before `#`.
- No aliases or abbreviated commands/options in scripts; avoid scripts that call scripts that call scripts.
- Do not source scripts from tool start-up files (except procedure definitions).
- `{}` is a hard quote in Tcl (no variable substitution); use `"..."` when substitution is needed.
- Use `set_app_var` for tool variables: a typo raises an error instead of silently creating a new variable.
- Collections are not Tcl lists: use `foreach_in_collection`, `add_to_collection`, `remove_from_collection`, `-filter`.

## 6. Verification before running optimisation

```tcl
current_design TOP
if {[link] == 0}         { echo "Linking Error";      exit }
if {[check_design] == 0} { echo "Check Design Error"; exit }
source -echo -verbose TOP.sdc
report_port -verbose          ;# ports missing input/output delay
report_clock ; report_clock -skew
check_timing                  ;# unconstrained endpoints, missing/multiple clocks, clock gating
report_timing_requirements -ignored
```

- Link explicitly: auto-link problems are only warnings and the tool may run hours on a design with unresolved references.
- In batch mode errors do not stop the script; test return values.
- Syntax-check constraint files with the tool's checker (e.g. `dcprocheck`).
- Zero-interconnect sanity check before layout: with wire load forced to zero, slack should be positive or only slightly negative (~1 %). Large violations mean netlist or constraints are wrong.

## 7. Reading timing reports

Report sections: path info (start/endpoint, group, max/min, corner) -> data arrival (clock network delay + input external delay + cell/net increments) -> data required (capture edge + network delay - uncertainty - library setup) -> slack.

- Uncertainty and output delay appear negative because they are subtracted from required time.
- The increment on a cell output = cell delay + net delay at its input; use `-input_pins` to see net delay separately.
- The increment at an input port is the time for the driven transition to reach the switching threshold (from `set_driving_cell`), not wire delay.

Useful options:

| Option | Purpose |
|---|---|
| `-delay max/min` | setup / hold |
| `-from -to -through` | select paths; multiple `-through` = AND, list in one `-through` = OR |
| `-group <name>` | worst path of one group |
| `-max_paths N` | N worst paths, one per endpoint |
| `-nworst M` | up to M paths per endpoint |
| `-input_pins -nets -capacitance -transition_time -significant_digits` | detail |

Analysis order after every optimisation step: `report_constraint -all_violators` first (no violations = stop), then `report_timing` with options, then `report_qor` / `report_path_group`.

### Diagnostic patterns

| Symptom | Likely cause | Action |
|---|---|---|
| WNS > 20-30 % of period on an I/O path | over-constrained I/O, wrong budget, combinational path sharing sequential I/O delays | review I/O delays; virtual clock + false path (4.2); separate I/O path groups |
| reg->reg slightly violating and not improved | in the same group as a badly violating I/O path | separate path groups; critical range on clock group |
| multicycle path still single-cycle, or impossible hold | missing multicycle or missing `-hold N-1` | fix exception; check `-ignored` |
| exception has no effect | invalid object, no warning | `report_timing_requirements -ignored`, `reset_path` |
| cross-domain path violates | missing clock group | `set_clock_groups -asynchronous`; verify synchronisers |
| muxed clocks analysed with one clock only | one clock per register by default | `timing_enable_multiple_clocks_per_reg` + clock groups |
| two skew reports disagree | global skew (whole domain, no derate) vs local skew (related flop pairs, with derate) | judge real skew from local skew (`report_clock_timing -type skew`) |

## 8. Checklist

- [ ] Library time unit confirmed; `reset_design` once.
- [ ] Clocks with split setup/hold uncertainty, source + network latency, transition.
- [ ] Generated clocks with their own latency; virtual clocks where needed.
- [ ] I/O delays exclude clock ports; `-add_delay` / `-clock_fall` where needed; assumptions documented.
- [ ] Driving cells and loads on all ports; operating condition set.
- [ ] Correct clock group type; multicycle setup N + hold N-1; no ignored exceptions.
- [ ] `link`, `check_design`, `check_timing`, `report_port -verbose`, `report_clock -skew` clean.
- [ ] Post-CTS constraints: propagated clocks, uncertainty reduced to jitter + margin, slow corner for setup, fast corner for hold.