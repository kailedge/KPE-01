# KPE-01 release candidate: freeze status

Classification: **release candidate, every checklist item met.** The one
condition that was outstanding, a precheck on the exact commit, is now met at
5b859e2 and the repository's status line reports it.

## Checklist

1. **Precheck on the exact commit: MET at 5b859e2.**
   Run 50352748413 at commit 5b859e2 ran every job with a real runner: gds
   success (7 steps), gl_test success (6 steps), precheck success (4 steps) with
   all 10 checks green, docs success. The viewer job failed at its deploy step
   because GitHub Pages is not enabled for the repository ("Failed to create
   deployment (status: 404)"); it is now disabled in the workflow rather than
   left red, and nothing about the design depends on it. The earlier runs that failed with zero steps and no runner were an
   outage and were never counted as passes. The status line in the repository now
   states the precheck result.

2. **Final-netlist gate-level simulation logs: MET.**
   `gl_test.log`: the project's own test/test.py under cocotb 1.8 with iverilog,
   against the netlist `tt_um_kpe01.v` from this run's tt_submission
   (sha256 e602c1f424c98d37...), with the open IHP PDK cell models
   sg13cmos5l_stdcell.v (sha256 485945f1b167daa6...) and sg13cmos5l_udp.v
   (sha256 5491a3edf7468792...) from IHP-GmbH/IHP-Open-PDK main.
   Result: test.load_commit_and_run PASS, 118,225 ns simulated, 0 failures.

3. **Post-antenna timing reports, three corners: MET.**
   `timing-reports/runs/wokwi/56-openroad-stapostpnr/<corner>/`, 23 files per corner,
   from the run that carries the antenna diodes. Worst setup slack at the slow corner
   reads 0.06034817261170759 in ws.max.rpt, which is the 60 picoseconds quoted in the
   datasheet.

4. **The GDS corresponds to the source commit: MET, and how it was checked.**
   The flow writes its own provenance into the submission: `commit_id.json` records
   commit ed8cd335ade9c33d88372cf9c2a5854dcdd7ca7c, the repository, and workflow run
   50280719374. That commit is the run's head_sha as returned by the GitHub API, and
   it is the commit whose tree hash fa033ddf4cb21783d8dd927dbb13a8f6e197391e this
   package was assembled from. Three independent records agree, and the GDS in this
   directory is the artifact that run uploaded: sha256
   786d30e0bd07dca4f5989d331846f21d28f0c29ebdf69563fe231eaa9ebf30e4.

5. **Datasheet and artifacts frozen against that commit: MET, published at 8618bda.**
   The repository is public at https://github.com/kailedge/KPE-01, default branch
   timing-40mhz. 8618bda was the head when this item was written; later commits
   add the formal watchdog fix, the revised paper and documentation corrections,
   none of which change a source file, a constraint or a program, and the table
   below names the commit behind every artifact. That commit is eb2c68d plus three commits that change
   no design source, no constraint and no program: the vendored PDK removal (438 files
   now, was 440), the status line, and a toolchain default. History is intact, so
   commit_id.json inside the GDS still names ed8cd33 and the provenance chain holds.

### Superseded note on item 5
   The datasheet text (docs/info.md, docs/writeup.md, README.md, MANIFEST.json) is
   frozen at eb2c68d, which is ed8cd33 plus the documentation-only commits b1cfd57 and
   eb2c68d. Those two commits touch no source, no constraint and no program, so the
   built GDS is unchanged by them; the rebuild in run 50336367566 exists to prove that
   rather than to assume it.

## Every artifact, and the commit and run it came from

One table, so no number in this repository has to be traced through prose. A
commit that is not the current head is not a problem as long as the artifact it
produced is named with it; commits after ed8cd33 change no source, constraint or
program, and the commits after 7ca15e4 change no source at all.

| Artifact | Commit | Run or method |
|---|---|---|
| GDS `tt_um_kpe01.gds`, sha256 786d30e0bd07dca4f5989d331846f21d28f0c29ebdf69563fe231eaa9ebf30e4 | ed8cd33 | 50280719374, gds job |
| Post-route static timing, three corners (`reports/timing-3corner/`) | ed8cd33 | 50280719374, step 56-openroad-stapostpnr |
| Gate-level simulation of the hardened netlist (`reports/gatelevel-simulation.log`), 118,225 ns, 0 failures | ed8cd33 | 50280719374, gl_test job |
| Post-route area: 1,165,280 um2 instance area, 677,219 um2 standard cells, 488,061 um2 fill, 126,315 um2 antenna, on a 1724.16 x 710.64 um die | 7ca15e4 | 50347760832 |
| Tiny Tapeout precheck, 10 of 10 | bffc94d (also 6660c6e) | 50865725774, all 4 jobs green (prior 50450294399 passed 4/4 design jobs, viewer failed on Pages 404) |
| Paper `reports/kpe01-paper.pdf`, 6 pages | 6660c6e | built locally from the tree, committed |
| Formal: 26 SymbiYosys configurations, 26 pass, watchdog trip proved from reset with no depth bound | 5414711 | run locally with sby, no CI job |
| Simulation suite, ALL PASS (directed 38, model 38, random 300 cases / 61,680 cycles, Verilator vs CXXRTL 338, assembler 6, protocol 14, length sweep 32) | 5414711 | run locally on a clean build, no CI job |
| Synthesis areas in the README | ed8cd33 tree | `synthesis/synth.sh`, local, Yosys |

## The qualification that travels with the 40 MHz claim

The slow-corner setup margin at the rated frequency is 60 picoseconds. That is the
principal technical qualification on the 40 MHz claim and it must not be represented
as generous headroom.

## The board clock

The part closes at 40 MHz with 60 ps of slow-corner setup margin, so the demo
board must be clocked at 40 MHz. The RP2350 on the board generates the clock by
dividing its 120 MHz core clock by a whole number, and 120/3 = 40 MHz exactly.
The board's default 60 MHz is above the closed rating and is not a supported
operating frequency; nothing in the hardware prevents it, so this is a
documentation requirement that the bring-up has to honour.
