# KPE-01 release candidate: freeze status

Classification, in the owner's words: **release candidate, conditionally ready for
sign-off.** The condition is one outstanding check, named in item 1 below.

## Checklist

1. **Precheck on the exact final commit: NOT MET.**
   The run that produced this GDS (50280719374, head ed8cd33) had its precheck and
   gate-level jobs fail without ever starting: zero steps, empty runner name, failed
   within seconds, four attempts, while the same label served the gds job earlier in
   the same run. That is a runner-availability failure, not a result, and it is not
   counted as a pass. A build of the final commit eb2c68d is queued as run
   50336367566; this item stays open until a precheck actually executes and passes on
   that commit.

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
   timing-40mhz, head 8618bda. That commit is eb2c68d plus three commits that change
   no design source, no constraint and no program: the vendored PDK removal (438 files
   now, was 440), the status line, and a toolchain default. History is intact, so
   commit_id.json inside the GDS still names ed8cd33 and the provenance chain holds.

### Superseded note on item 5
   The datasheet text (docs/info.md, docs/writeup.md, README.md, MANIFEST.json) is
   frozen at eb2c68d, which is ed8cd33 plus the documentation-only commits b1cfd57 and
   eb2c68d. Those two commits touch no source, no constraint and no program, so the
   built GDS is unchanged by them; the rebuild in run 50336367566 exists to prove that
   rather than to assume it.

## The qualification that travels with the 40 MHz claim

The slow-corner setup margin at the rated frequency is 60 picoseconds. That is the
principal technical qualification on the 40 MHz claim and it must not be represented
as generous headroom.
