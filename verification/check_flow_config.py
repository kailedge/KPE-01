#!/usr/bin/env python3
"""Fail when a hardening run would time a virtual clock by accident.

LibreLane writes the run's timing constraints from the resolved config. With
CLOCK_PORT unset it falls back to a virtual clock and never constrains the
design's own clock, so a run can report zero setup and hold violations and
infinite register-to-register slack while having timed nothing inside the
design. That is what run 49425232606 did, and it was only visible afterwards,
by reading the metrics file and the SDC.

A tree may harden unconstrained on purpose, but that has to be declared rather
than left out. The declaration is hardening-clock.json at the repository root,
and it must name the tagged baseline it refers to. Three outcomes:

  pass   the config names a clock port
  pass   the tree declares itself deliberately unconstrained, naming a baseline
  fail   neither, which is the omission that let run 49425232606 through

The declaration is not written into the flow config on purpose: an unknown key
there would be handed to LibreLane, and this check must never change what the
flow is asked to build.

Usage: check_flow_config.py [config.json]
"""

import json
import pathlib
import sys

DECLARATION_FILE = "hardening-clock.json"
DECLARATION_KEY = "unconstrained_clock_baseline"


def read_json(path):
    return json.loads(pathlib.Path(path).read_text())


def clock_port(cfg):
    port = cfg.get("CLOCK_PORT")
    if port is None:
        return None
    port = str(port).strip()
    return None if port == "" or port.lower() == "none" else port


def declared_baseline(path):
    p = pathlib.Path(path)
    if not p.exists():
        return None
    try:
        decl = read_json(p)
    except ValueError as exc:
        print(f"{p}: declaration is not valid JSON: {exc}")
        return None
    baseline = decl.get(DECLARATION_KEY)
    if not isinstance(baseline, str) or not baseline.strip():
        return None
    return baseline.strip()


def main(argv):
    config = argv[1] if len(argv) > 1 else "src/config.json"
    # The declaration belongs to the tree the config came from, so it is looked
    # up beside that config rather than in the working directory.
    decl_path = pathlib.Path(config).resolve().parent.parent / DECLARATION_FILE
    try:
        cfg = read_json(config)
    except (OSError, ValueError) as exc:
        print(f"{config}: cannot read config: {exc}")
        print("FAIL: cannot tell whether this run would constrain the clock")
        return 1

    port = clock_port(cfg)
    baseline = declared_baseline(decl_path)

    if port is not None:
        print(f"{config}: CLOCK_PORT = {port}")
        if baseline is not None:
            print(f"note: {decl_path} also declares {baseline}; the clock port wins")
        print("PASS: the hardening config names a clock port")
        return 0

    if baseline is not None:
        print(f"{config}: CLOCK_PORT is unset")
        print(f"{decl_path}: deliberately unconstrained, baseline {baseline}")
        print("PASS: this tree declares an unconstrained run rather than omitting the clock")
        return 0

    print(f"{config}: CLOCK_PORT is unset")
    print(f"{decl_path}: no {DECLARATION_KEY} declaration")
    print("FAIL: this run would time a virtual clock and constrain nothing inside the design")
    return 1


if __name__ == "__main__":
    sys.exit(main(sys.argv))
