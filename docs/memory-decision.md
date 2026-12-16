# Instruction store: the measurement and the decision

## How these numbers were produced

IHP SG13G2 typical corner, 1.20 V, 25 C, `sg13g2_stdcell_typ_1p20V_25C.lib`.
Yosys 0.71+243 with a working abc, from the YosysHQ oss-cad-suite 2026-12-13
linux-x64 build. Flow:

```
read_verilog -sv <sources>
hierarchy -top <top>; flatten; proc; opt; fsm; opt; memory; opt;
techmap; opt; dfflibmap -liberty <lib>; abc -liberty <lib>;
opt_clean; stat -liberty <lib>
```

`Chip area for module` from `stat -liberty`, so every cell is a real SG13G2
standard cell. These are measured areas, not estimates. No wire load and no
clock tree, so a placed design will be larger.

The competition budget used here is 1.0 mm2 for an 8x4 tile array, from the
brief.

## Results

| Option | Chip area um2 | Share of 1.0 mm2 | Read latency |
|---|---:|---:|---|
| 256 x 32 in flip-flops | 671,303.5 | 67.1 % | 1 cycle |
| 128 x 32 in flip-flops | **349,599.8** | **35.0 %** | 1 cycle |
| 256 x 32 SRAM macro | 74,438.2 | 7.4 % | 2 cycles |

The store on its own, measured separately:

| Store | Chip area um2 |
|---|---:|
| 128 x 32 in flip-flops | 324,249.0 |
| 256 x 32 in flip-flops | 646,353.8 |

Core logic without the instruction store is 671,303.5 - 646,353.8 = 24,949.7 um2.
That is the whole sequencer, register file, ALU, synchronisers, edge logic,
watchdog and pin control. The instruction store is 92 % of the 128 x 32 build and
96 % of the 256 x 32 build.

The SRAM figure is that 24,949.7 um2 of logic plus the macro area of 49,488.5 um2
read from `RM_IHPSG13_1P_256x32_c2_bm_bist_typ_1p20V_25C.lib`.

## The decision

**128 x 32 in flip-flops, 349,599.8 um2, 35.0 % of the budget.**

- 256 x 32 in flip-flops is rejected. At 67.1 % it leaves 0.33 mm2 for the
  top-level wrapper, the serial program loader, pin multiplexing and the pad
  ring, none of which exists and all of which is on the critical path to
  18 January. It also makes a 256-to-1 read multiplexer the likely critical
  path, which is a timing risk I cannot measure here.
- The SRAM macro is rejected for Rev 0.3 even though it is by far the smallest
  at 7.4 %. The `c2` macro has a two-cycle synchronous read, so the fetch needs
  a third state and every instruction takes three cycles instead of two. It also
  needs the macro merged into the layout, which the Tiny Tapeout flow does not
  do for you, and that is a schedule risk in front of a five-week deadline.
  This is the option to revisit first if the wrapper turns out to be small: it
  is the only option that leaves room for a larger program store or a second
  execution context, and 35.0 % against 7.4 % is a large margin to give up.
- 128 x 32 in flip-flops keeps the one-cycle read and therefore the two-state
  fetch that is verified, needs no hard macro, and leaves about 0.65 mm2 for
  everything still to be built. 128 instructions is ample for protocol
  emulation: a protocol transaction is tens of instructions.

## The verified configuration

The whole suite was run against `PROGRAM_DEPTH = 128`, `PC_WIDTH = 7`, which is
the decision above. The pass counts in the report are for that configuration.

## What this does not establish

- **No static timing analysis.** No OpenSTA or other STA binary is present in
  the oss-cad-suite build or anywhere else in this environment, so nothing here
  says the design closes at 60 MHz. The 60 MHz target is unverified and no
  timing closure is claimed.
- No placement, no routing, no DRC, no LVS.
- No wire load and no clock tree; a placed design will be larger than these
  numbers.

## Rev 0.4: the SRAM switch is built, and it is not free

`kpe01_core` now has a `USE_SRAM` parameter. `USE_SRAM=0` is the flip-flop store
with an asynchronous read and one fetch state; `USE_SRAM=1` instantiates
`kpe01_progmem_sram`, which models the `RM_IHPSG13_1P_256x32` macro's two-cycle
synchronous read, and the core spends one extra state (`S_FETCH2`) before
executing. Both build. `verification/build_sim.sh` selects between them with
`KPE_USE_SRAM`.

Measured, on the same suite, both runs:

| Store | Directed | vs model | Random differential |
|---|---|---|---|
| flip-flop (`USE_SRAM=0`) | 38 cases, 106 assertions, 0 failures | 0 failures | 0 failures |
| SRAM (`USE_SRAM=1`) | 38 cases, 106 assertions, **31 failures** | **36 failures** | **277 failures** |

The SRAM build is not functionally equivalent to the flip-flop build. The extra
fetch state adds one clock to every instruction fetch, which shifts every
timing-sensitive behaviour: `WAIT` counts, edge-wait timeouts and the watchdog
all fire a cycle later than the program expects. For a protocol emulator, where
cycle-exact pin timing is the entire product, one extra cycle per instruction is
not a detail.

So the 3.5x area saving (383,669 um2 down to about 110,800 um2) is real in area
and not free in behaviour. Making the SRAM a genuine drop-in needs one of:

1. **Prefetch.** Fetch the next instruction while the current one executes, so
   the macro's second read cycle is hidden behind execution. This is the right
   answer and it is a core redesign, not a parameter.
2. **Re-baseline every timing expectation** on a one-cycle-slower machine. That
   changes the product: a program written for the flip-flop part would not time
   the same on the SRAM part, which defeats the point of a programmable part.

Recommendation: keep the flip-flop store as the default. Treat the SRAM as a
prefetch project with its own verification, not as a switch that can be flipped
late. The area is comfortable either way: 383,669 um2 is 31.3% of the 8x4 die area
of 1,225,257 um2 (1724.16 x 710.64 um), measured against the real tile size from
`tt-support-tools`.

One implementation note worth keeping: `debug_state` reports `S_FETCH2` as
`S_FETCH`, because the extra wait is a pipeline detail rather than architectural
state. That does not hide the timing difference above; the failures are in
`WAIT` and watchdog behaviour, not in the state field.
