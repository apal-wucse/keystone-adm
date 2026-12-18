"""Run one CBMC invocation, save its log, and check its expected result."""

import argparse
from pathlib import Path
import re
import subprocess
import sys


def run(log_path, command, *, strict=False, reach=(), control=None, emit=print):
    """emit prints one line; a parallel caller passes a function that buffers."""
    emit(f"=== {log_path.stem}", flush=True)
    with log_path.open("w") as log:
        rc = subprocess.run(command, stdout=log, stderr=subprocess.STDOUT).returncode
    lines = log_path.read_text(errors="replace").rstrip().splitlines()
    expected = {"reach: " + name for name in reach}
    if control:
        expected.add(control)

    failures = set()
    for line in lines:
        if line.endswith(": FAILURE"):
            # CBMC prints "[property.id] line N description: FAILURE".
            match = re.fullmatch(r"\[[^\]]+\] (?:.* )?line \d+ (.*): FAILURE", line)
            failures.add(match[1] if match else line)
            emit(line)
        elif line.startswith(("** ", "VERIFICATION ")):
            emit(line)

    missing = expected - failures
    for name in sorted(missing):
        emit(f"Expected failure missing: {name}")
    # The historical negative control requires one named failure and may produce others.
    unexpected = failures - expected if not control else set()
    status = "VERIFICATION FAILED" if expected else "VERIFICATION SUCCESSFUL"
    complete = rc in (0, 10) and bool(lines) and lines[-1] in (
        "VERIFICATION SUCCESSFUL", "VERIFICATION FAILED"
    )
    if not complete:
        emit(f"CBMC did not complete (exit {rc}). See {log_path}", file=sys.stderr)
        return 1
    if missing or unexpected or rc != (10 if expected else 0) or lines[-1] != status:
        emit(f"Unexpected CBMC result. See {log_path}", file=sys.stderr)
        return int(strict)
    return 0


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--strict", action="store_true")
    parser.add_argument("log", type=Path)
    kind = parser.add_mutually_exclusive_group()
    kind.add_argument("--reach", nargs="+", default=[])
    kind.add_argument("--control")
    if "--" not in sys.argv or sys.argv[-1] == "--":
        parser.error("supply the CBMC command after --")
    split = sys.argv.index("--")
    args = parser.parse_args(sys.argv[1:split])
    sys.exit(run(args.log, sys.argv[split + 1:], strict=args.strict, reach=args.reach, control=args.control))
