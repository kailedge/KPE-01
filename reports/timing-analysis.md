# KPE-01 Timing & Physical-Flow Analysis

Analysis of the Rev 0.4 post-route timing reports (`reports/timing-3corner/`)
and the three experiments on branch `margin-slow-corner`.

## 1. Post-route corner summary (`ed8cd33`, 25.0 ns / 40 MHz)

| Corner | Setup worst slack (ns) | Hold worst slack (ns) | `max_slew` / `max_fanout` / total `(VIOLATED)` lines in `checks.rpt` |
|---|---:|---:|---|
| `nom_slow_1p08V_125C` | **+0.060** (40.10 MHz) | +0.589 | 1,500 slew / 2,136 fanout / 3,973 total |
| `nom_typ_1p20V_25C` | +9.486 (64.46 MHz) | +0.274 | 2,496 total |
| `nom_fast_1p32V_m40C` | +14.325 (98.86 MHz) | +0.099 | 2,489 total |

## 2. Root cause of the 60 ps slow-corner bottleneck

From `reports/timing-3corner/nom_slow_1p08V_125C/checks.rpt` (lines 77–266):

- **Startpoint:** `_27707_/Q` (`u_top.ld_rsel`, from `kpe01_loader`)
- **Buffer/slew cascade:** passes through multiple weak `sg13cmos5l_buf_1` cells
  each driving fanout 17 (`fanout1461`, `fanout932`, `fanout814`, `fanout728`,
  `fanout661`, `fanout196`), inflating slew to **2.1–2.3 ns** before reaching
  `_18505_` (`nand3_1`, +1.79 ns) and `_18507_` (`nand4_1`, **+3.18 ns**,
  **3.83 ns** output slew).
- **Hold-buffer collision on the critical path:** the final two cells before
  `_28034_/D` are `hold5934` and `hold5935` (`sg13cmos5l_dlygate4sd3_1`), adding
  **+1.33 ns** directly to the worst setup path (`0.667 ns + 0.665 ns`).
- **Timing budget:** data arrival `25.713 ns` vs data required `25.773 ns` →
  **+0.060 ns** slack.

## 3. Why all three `margin-slow-corner` experiments failed to improve slack

| Commit | CI run | Knob changed | Outcome |
|---|---|---|---|
| `ebdd570` | `50450845469` | `PDN_VPITCH: 50 -> 100` | **Regression:** slow setup dropped from `+0.060 ns` to `-1.728 ns`; failed `gds` setup checker. |
| `6808e68` | `50464816221` | `DIODE_PADDING: 4 -> 2` | **Inert:** exact same 23,206 antenna cells and `+0.060348 ns` slack. |
| `bd82220` | `50483333043` | `GRT_ANTENNA_REPAIR_MARGIN: 50 -> 20` | **Inert:** exact same 23,206 antenna cells and `40.0968 MHz` worst corner. |

The `50483333043` log explains why both diode-tuning knobs were inert:
1. `runs/wokwi/42-odb-heuristicdiodeinsertion` unconditionally inserts **23,206**
   `sg13cmos5l_antennanp` cells *before* `43-openroad-repairantennas` runs.
2. `repair_design` runs earlier (`-slew_margin 20.0 -cap_margin 20.0`) before
   those 23,206 diodes load the nets, leaving 1,500 `max_slew` and 2,136
   `max_fanout` violations post-route.

## 4. Recommended next actions

### Flow-only (Rev 0.4 safe)
1. **Disable heuristic blanket diode insertion (`RUN_HEURISTIC_DIODE_INSERTION: false`)**
   and rely on targeted `43-openroad-repairantennas` (which actually fixes the
   two cumulative-area nets without spraying 23,206 diodes across the entire
   128:1 read mux).
2. Keep `PDN_VPITCH: 50.0` (100 µm regressed timing).
3. Test `MAX_FANOUT_CONSTRAINT` (e.g. 10–12) and check whether tightening
   post-route resizing eliminates `buf_1` fanout-17 slew cascades and removes
   `hold5934`/`hold5935` from the setup path.

### RTL-level (implemented on branch `rev0.5`)
1. **Keep `mem_raddr` one mux level deep (`prog_rsel ? prog_raddr : pc`)** —
   gating `prog_rsel` with `core_stopped` (`state == S_STOP || state == S_HALT`)
   was tried in CI run `51830123847`, putting the FSM in series with the 128×32
   read mux. That shattered 183 `sg13cmos5l_mux4_1` cells into discrete gates
   (`+1,597` ABC gates, `+2.55 ns` ABC delay, `21.86 → 205.00` initial routing
   overflow, `Metal3` `82.63%` with `25,062` overflowed edges, `[GRT-0116]`).
   Reverted on `rev0.5`; `kpe01_loader` already guarantees `prog_rsel == 0`
   during execution.
2. **2-FF synchronizer on `cfg_n`** in `kpe01_top.sv` to guard reset-release
   metastability.
3. **Cycle-exact SRAM prefetch (`USE_SRAM=1`)** — replaces the 324k µm²
   flip-flop store + 128:1 mux with `RM_IHPSG13_1P_256x32` (49.5k µm²),
   eliminating both the routing congestion and the primary timing path.
4. **Targeted antenna repair on `rev0.5` (`RUN_HEURISTIC_DIODE_INSERTION: false`)**
   — removes the blanket heuristic pass (`18,335`–`23,206` cells / `126k µm²`
   in Rev 0.4 run `50865725774`) in favor of `OpenROAD.RepairAntennas` with
   `DIODE_PADDING: 4` and `GRT_ANTENNA_REPAIR_MARGIN: 50`.
