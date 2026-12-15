#!/usr/bin/env python3
"""Fail when the hardening config names no clock port.

LibreLane writes the run's timing constraints from the resolved config. With
CLOCK_PORT unset it falls back to a virtual clock and never constrains the
design's own clock, so the flow can report zero setup and hold violations and
infinite register-to-register slack while having timed nothing inside the
design. That is what run 49425232606 did, and it was only visible by reading
the metrics and the SDC afterwards.

Usage: check_flow_config.py [config.json ...]
Defaults to src/config.json. Point it at a run's config.json to check what the
flow actually resolved rather than what the repository asked for.
"""

import json
import pathlib
import sys


def main(argv):
    paths = argv[1:] or ["src/config.json"]
    bad = []
    for path in paths:
        try:
            cfg = json.loads(pathlib.Path(path).read_text())
        except (OSError, ValueError) as exc:
            print(f"{path}: cannot read config: {exc}")
            bad.append(path)
            continue
        port = cfg.get("CLOCK_PORT")
        if port is None or str(port).strip() == "" or str(port).lower() == "none":
            print(f"{path}: CLOCK_PORT is unset, so the flow would time a virtual clock only")
            bad.append(path)
        else:
            print(f"{path}: CLOCK_PORT = {port}")
    if bad:
        print("FAIL: the hardening config does not name a clock port")
        return 1
    print("PASS: the hardening config names a clock port")
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
