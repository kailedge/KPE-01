# Precheck plan

What the first Tiny Tapeout run will do, what it needs, and what would make it
fail. **Nothing in this document has been run.** The GDS and the precheck are
deliberately not started.

## Where these facts come from

The competition and flow details below are taken from the Tiny Tapeout
competition page (`tinytapeout.com/competitions/jane-street-tt-protocol-emulator/`,
read 14 December 2026) and from the Tiny Tapeout IHP Verilog template's
`info.yaml` and `.github/workflows/gds.yaml`. They are external facts that will
change: re-read the page before the submission, because a rule that moved
between now and January would make this document wrong.

Competition facts as read:

| | |
|---|---|
| Deadline | 18 January 2027 |
| Shuttle | March 2027, CMOS5L, IHP 130 nm |
| Max area | 8x4 tiles, 32 tiles, about 202 x 155 um each, about 1.0 mm2 |
| Pins | 24 digital: 8 in, 8 out, 8 bidirectional, plus clock and reset |
| Clock | no target; 60 MHz is stated as acceptable |
| Cell guidance | about 1K logic cells per tile |
| SRAM | IHP SRAM macros allowed, more than one, if it fits and passes precheck |

## What the workflow runs

`.github/workflows/gds.yaml` in this tree follows the template. Five jobs:

1. **gds**: `TinyTapeout/tt-gds-action@ttihp27a` with `pdk: ihp-sg13cmos5l`. Installs
   the PDK and the open hardening flow, hardens `tt_um_kpe01` to GDS, and reports
   utilisation and cell usage. This is the job that must be green.
2. **precheck**: `TinyTapeout/tt-gds-action/precheck@ttihp27a`. Checks the GDS
   against the shuttle's rules.
3. **gl_test**: `TinyTapeout/tt-gds-action/gl_test@ttihp27a`. Gate-level
   simulation. The competition strongly recommends this.
4. **viewer**: publishes the layout preview to Pages.
5. **docs**: `TinyTapeout/tt-gds-action/docs@ttihp27a`. Builds the datasheet PDF
   from `info.yaml`.

Two things that were the most likely to have moved, now checked against the
primary sources rather than the template:

- the **action tag** must match the shuttle being targeted. It is `ttihp27a`,
  the March 2027 CMOS5L shuttle. The template ships `ttsky27a`, which would
  harden this design with the wrong PDK; that was the state of this tree before
  the competition page and the template were read on 14 December 2026.
- the **`pdk` input value** for IHP. The template ships `sky130A`. This tree
  says `ihp-sg13cmos5l`, which the action's own list of accepted values
  includes.

Both were validated locally against `tt-support-tools`: the `info.yaml` in this
tree is accepted for `ihp-sg13cmos5l` and for `ihp-sg13g2`, the tiles parse as
8x4, the die is `0 0 1724.16 710.64`, and the top module is `tt_um_kpe01`.

## What `info.yaml` must say

- `top_module` must start with `tt_um_` and be unique. This tree uses
  `tt_um_kpe01`. A GitHub username would make it unambiguously unique and is
  worth doing before publication.
- `source_files` must list every file under `src/`, one per line, and must match
  `PROJECT_SOURCES` in `test/Makefile`. They are read by different parts of the
  flow and drift silently if only one is updated.
- `tiles: "8x4"` is correct for this competition. Note that the generic template
  lists 1x1 through 8x2 as valid, because those are the standard shuttle options;
  8x4 is specific to this competition. If the precheck's info.yaml validator
  only accepts the standard list it will reject 8x4, and that is a question for
  Jane Street rather than something to work around.
- `pinout` must describe all 24 pins with no additions or deletions.

## What would make the first run fail

In rough order of likelihood:

1. **Area and utilisation.** Measured mapped cell area is 385,084 um2 against
   about 1.0 mm2 of nominal tile area, so 38% before clock-tree buffers and
   routing. That is comfortable, but nominal tile area is not usable area: the
   flow needs room for the clock tree, power, and routing, and a design at 38%
   of nominal can still fail to route if the cells are badly shaped. The
   flip-flop program store is 84% of the design and is regular, which helps.
2. **The action tag or the pdk identifier.** A parameter mismatch fails the job
   before the design is looked at.
3. **The `tt_um_` naming and the source list.** Cheap to get right, and the
   precheck checks it.
4. **Pin count and direction.** The design uses all 24 pins. `uio_oe` must be
   driven on every pad, including in configuration mode; the top drives it from
   the pad mux in both modes.
5. **Reset behaviour.** Flops do not start at a known value on an ASIC. The
   design reaches a defined state only through `rst_n`, and the part loses its
   state when deselected, so the program must be reloaded after reselection.
   Anything that assumed power-up zeroes would fail in silicon and may be caught
   by the gate-level test.
6. **The SRAM macro**, if the memory decision flips to it. A macro needs
   placement constraints, and a macro integration problem is exactly the kind of
   thing that should be discovered now rather than in January.

## Not covered by the precheck at all

- **Timing.** The open toolchain in this tree has no static timing analyser. The
  hardening flow does its own timing analysis, and that is where any timing
  number will come from. No timing closure is claimed anywhere in this tree.
- **Functional correctness.** The precheck checks the GDS against the shuttle
  rules, not the design against the specification. That is what
  `verification/run_verification.py` and the loopbacks are for.
- **The physical loader.** No board bring-up exists.

## Reproducing the measured numbers locally

The two liberty files in `pdk/` are vendored from IHP-Open-PDK (Apache-2.0) so the
area figures reproduce exactly:

```
https://raw.githubusercontent.com/IHP-GmbH/IHP-Open-PDK/main/ihp-sg13g2/libs.ref/sg13g2_stdcell/lib/sg13g2_stdcell_typ_1p20V_25C.lib
https://raw.githubusercontent.com/IHP-GmbH/IHP-Open-PDK/main/ihp-sg13g2/libs.ref/sg13g2_sram/lib/RM_IHPSG13_1P_256x32_c2_bm_bist_typ_1p20V_25C.lib
```

Local synthesis and area:

```sh
sh synthesis/synth.sh
```

This is `abc` mapping against the liberty. It is not the hardening flow, and its
area will not match the GDS action's exactly.

## Expected first-run configuration, checked against ours

Taken from `tt-support-tools` (`librelane_utils.py`, `tech.py`,
`tech/ihp-sg13cmos5l/`) and the template's `src/config.json`. The action builds
the LibreLane config itself; a project only supplies `src/config.json` overrides
and `info.yaml`.

What the action sets for us:

| Setting | Value | Ours |
|---|---|---|
| `DESIGN_NAME` | `info.yaml` `top_module` | `tt_um_kpe01` |
| `DIE_AREA` | `tile_sizes(ihp-sg13cmos5l)["8x4"]` = `0 0 1724.16 710.64` | matches |
| `FP_DEF_TEMPLATE` | `tech/ihp-sg13cmos5l/def/tt_block_8x4_pgvdd.def` | exists in tt-support-tools |
| `VDD_PIN` / `GND_PIN` | `VPWR` / `VGND` | not driven by us; the flow adds them |
| `RT_MAX_LAYER` | `Metal4` | n/a |
| `CLOCK_PORT` | `clk` | our port is named `clk` |
| `PL_TARGET_DENSITY_PCT` | 60 | see utilisation below |
| `CLOCK_PERIOD` | 20 ns (50 MHz) | **our `info.yaml` claims 60 MHz** |
| `FP_SIZING` | absolute | n/a |
| `RUN_CTS` | 1 | clock tree buffers are extra area on top of our 385,084 |
| `RUN_LINTER` | 1, with PDK models | our RTL is Verilator-legal |

**Pin placement matches.** The 8x4 DEF template defines exactly 43 pins:
`clk, ena, rst_n, ui_in[0..7], uio_in[0..7], uio_oe[0..7], uio_out[0..7],
uo_out[0..7]`. Our submission top `tt_um_kpe01` has exactly those 43, with those
names and directions. Pin placement comes from the template, not from us, so
there is nothing to configure.

**Utilisation.** The DEF's core rows run x 2.88 to 1721.28 um and y 3.78 to
703.08 um, so the placeable core is about 1,201,676 um2. Our mapped cell area is
385,084 um2, which is **32.0% of the core area**, against a placement target of
60%. That is comfortable, before clock-tree buffers.

## Three most likely failure modes, and what to change for each

**1. The clock period contradicts our advertised clock. (Most important, and not
a failure the flow will report.)**
The template default is `CLOCK_PERIOD: 20`, which is 50 MHz. Our `info.yaml` says
`clock_hz: 60000000`. If both stay as they are, the flow hardens and times the
design at 50 MHz while the datasheet claims 60 MHz, and nobody sees an error.
Change one: either set `"CLOCK_PERIOD": 16.67` in `src/config.json` to match the
60 MHz claim, or lower `clock_hz` to 50000000. Do not leave them disagreeing.
Because there is no STA in this tree, 16.67 ns is not verified here; the hardening
flow is the first thing that will check it, and it may not close.

**2. Global placement density (error `GPL-0302`).**
Unlikely at 32% of core, but the 128x32 flip-flop program store is a dense
regular array and can create local congestion even when the average is low. The
template's own comment says values up to 80 work well. Change
`PL_TARGET_DENSITY_PCT` to 70, then 80. If it still fails, the answer is the
memory decision, not the density.

**3. Linter failures (`RUN_LINTER: 1`, PDK models included).**
Our RTL was written against Yosys, which is permissive, and was only made
Verilator-legal late in Rev 0.4 (declaration order, and `check -assert` catching
duplicate drivers on `ld_raddr`). Lint warnings can be fatal in this flow. Run
`verilator --lint-only -Wall` on the submission top before the first GDS run
rather than discovering it in CI. Anything it flags that is cosmetic should be
fixed in the RTL, not silenced with a waiver.

## What we do not supply that the flow expects to derive

- **Constraints.** No SDC is supplied; the flow derives them from `CLOCK_PERIOD`.
  We have no multicycle or false paths declared because we have no timing
  analysis to justify any.
- **Clock tree.** `RUN_CTS: 1`. Our area number has no clock tree in it.
- **Power.** `FP_PDN_MULTILAYER: 0`, `FP_PDN_VPITCH: 38.87`. Not our concern, but
  it is why the die area is not all placeable.

## Primary sources: what Jane Street and Tiny Tapeout actually say

Read 14 December 2026 from `blog.janestreet.com/protocol-emulator-asic-competition/`
(including its FAQ, latest update 9 November 2026) and
`tinytapeout.com/competitions/jane-street-tt-protocol-emulator/`. These are
external facts and will move; re-read before the submission.

### Correction this forced: the action tag was wrong

The workflow in this tree used `TinyTapeout/tt-gds-action@ttsky27a` with
`pdk: sky130A`, which is the sky130 template's pair. Jane Street's FAQ names the
IHP release explicitly: "Use the latest `ttihp27a` release of the action." The
action's `pdk` input is a required choice of `gf180mcuD`, `ihp-sg13g2`,
`ihp-sg13cmos5l`, `sky130A`. Both are now `@ttihp27a` and `pdk: ihp-sg13cmos5l`.
Left as it was, the first run would have hardened this design with the wrong PDK.

### SRAM power

- IHP SRAM macros are allowed, including more than one, with no limit beyond
  area, provided everything fits and passes precheck.
- The known failure: the power grid generator cuts its stripes around macros,
  which can leave a macro unpowered or cause power-pin failures in precheck.
  Tiny Tapeout's CMOS5L SRAM example has an `ExtendPowerStripes` step that fixes
  it. A custom `pdn_cfg.tcl` is fine **but still needs that step**.
- Do not edit only the LEF to get past precheck. The chip's top level places
  vias wherever the LEF says the power pins are, so a LEF that disagrees with the
  GDS can leave the design unpowered.
- Afterwards check LVS matches and that the IR-drop report says all VPWR/VGND
  shapes are connected.
- Magic DRC errors inside an SRAM macro are not a problem: precheck and shuttle
  sign-off use KLayout DRC, not Magic.

Relevance here: our SRAM variant is not integrated and, as measured, is not
functionally equivalent without a prefetch. If that decision ever flips, the
`ExtendPowerStripes` step and the LVS/IR-drop checks above are part of the work,
not an afterthought.

### The demo board clock

- There is no target frequency. Pick one that closes timing after place and
  route and meets the protocols you want.
- The RP2350 generates the clock and Tiny Tapeout has confirmed 60 MHz is OK.
- Tiny Tapeout **measured** it at 60 MHz: the RP2350 runs at 120 MHz from the
  12 MHz crystal through its PLL with integer dividers only, and the PWM divides
  by exactly 2, so there is no fractional division. Duty cycle is 50% and jitter
  was below what they could measure.
- Frequency accuracy is only as good as the crystal: the board they measured ran
  at **+92 ppm**, and other boards will differ. For tight accuracy (their example
  is ±100 ppm for 10BASE-T) drive the clock pin from a dedicated oscillator.
- The path through the chip's mux and pads adds a few ns of jitter to outputs.

### Custom SDC files

- Yes. Add `PNR_SDC_FILE` and `SIGNOFF_SDC_FILE` to `src/config.json`, pointing
  at your SDC file. Tiny Tapeout's FAQ has a worked two-clock example.
- It **replaces the default constraints completely**, so it must define every
  clock and every I/O constraint itself.
- It only affects timing inside the design, **not** through the chip's mux and
  pads.

### Does a custom SDC change how we should state the clock claim?

No, and we should not add one. Three reasons:

1. Our design has a single clock on the `clk` port and no second clock domain,
   which is exactly the case the default constraints already handle correctly.
   A custom SDC would replace a correct default with something we would have to
   maintain and could get wrong.
2. An SDC governs only timing inside the design. It cannot make the pad and mux
   path faster, and it cannot improve the board crystal's accuracy. Quoting a
   number from an SDC run as a system-level clock guarantee would be wrong.
3. The claim that matters is the one in `info.yaml`. It should say the frequency
   the design is hardened for, and it must match `CLOCK_PERIOD` in
   `src/config.json` (16.67 ns for 60 MHz). That consistency is what the earlier
   section of this document covers.

What we should say, and not say:

- **Say:** the design is hardened and timed for a 40 MHz clock, and the board
  must be clocked at 40 MHz: the RP2350 divides its 120 MHz core clock by a whole
  number, and 120/3 = 40 MHz exactly. Tiny Tapeout's 60 MHz default is above the
  frequency this part closes at and is not a supported operating frequency.
- **Do not say:** that the chip guarantees 60 MHz at its pins, or that protocol
  timing is accurate to any particular tolerance. The board crystal was +92 ppm
  on the one board measured and varies; the mux and pad path adds jitter. Any
  protocol needing tight frequency accuracy needs an external oscillator, and the
  write-up should say so rather than let a judge assume otherwise.
