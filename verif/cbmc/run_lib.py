"""Check each (ADM size, SDK operation) in its own CBMC process."""

import argparse
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path
import resource
import sys

from check_result import run


# The harness compares this RV64 layout size with sizeof(AdmHeader) at compile time.
HEADER_BYTES = 272
WITNESSES = {
    "new": ("a region is added", "a zero-length region is kept"),
    "set": ("bytes are set", "a zero-size set is rejected"),
    "remove": ("a region is removed",),
    "reset": ("an ADM with a region is reset",),
}


def cases(max_bytes, max_regions):
    for size in range(HEADER_BYTES, max_bytes + 1):
        for op in WITNESSES:
            yield size, op, (), []

    for op, witnesses in WITNESSES.items():
        if op == "remove" and max_regions >= 2:
            witnesses += ("a region before another one is removed",)
        yield max_bytes, op, witnesses, ["-DREACH"]
    yield HEADER_BYTES, "reset", ("an operation completes on a shorter ADM",), ["-DREACH_SHORT"]


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--strict", action="store_true")
    parser.add_argument("--out", required=True, type=Path)
    parser.add_argument("--max-bytes", required=True, type=int)
    parser.add_argument("--max-regions", required=True, type=int)
    parser.add_argument("--memory-gib", type=int, default=16)
    parser.add_argument("--jobs", type=int, default=1)
    parser.add_argument("--region-unwind", required=True)
    parser.add_argument("command", nargs=argparse.REMAINDER)
    args = parser.parse_args()
    if len(args.command) < 2 or args.command[0] != "--":
        parser.error("supply the CBMC command after --")
    if args.max_bytes <= HEADER_BYTES:
        parser.error("LIB_S must exceed the header size for the shorter-ADM witness")
    if args.memory_gib <= 0:
        parser.error("--memory-gib must be positive")
    if args.jobs <= 0:
        parser.error("--jobs must be positive")
    # This driver is a separate process from make. All of its CBMC children
    # inherit the limit, including any solver they start.
    inherited = resource.getrlimit(resource.RLIMIT_AS)
    limit = min([args.memory_gib << 30] + [v for v in inherited if v != resource.RLIM_INFINITY])
    resource.setrlimit(resource.RLIMIT_AS, (limit, limit))
    print(f"lib: address-space limit {limit / (1 << 30):g} GiB per process", flush=True)
    args.out.mkdir(parents=True, exist_ok=True)

    def check(case):
        size, op, witnesses, flags = case
        tail = size - HEADER_BYTES
        clear_bound = size if op == "reset" else tail
        # The bulk-memory models scan the tail, or the entire array for reset.
        unwind = f"{args.region_unwind},memset.0:{clear_bound + 1},memcpy.0:{tail + 1}"
        command = [*args.command[1:], f"-DLIB_BYTES={size}", f"-DLIB_OP=OP_{op.upper()}",
                   f"-DLIB_HEADER_BYTES={HEADER_BYTES}", f"-DS_FIX={args.max_bytes}",
                   f"-DN_MAX={args.max_regions}", "--unwindset", unwind, *flags]
        suffix = "-reach" if witnesses else ""
        log = args.out / f"lib-{size}-{op}{suffix}.log"
        if args.jobs == 1:
            return run(log, command, strict=args.strict, reach=witnesses), []
        # Parallel cases buffer their report; it is printed in the order of the cases.
        report = []
        rc = run(log, command, strict=args.strict, reach=witnesses,
                 emit=lambda text, file=sys.stdout, flush=False: report.append((text, file)))
        return rc, report

    todo = cases(args.max_bytes, args.max_regions)
    if args.jobs == 1:
        for case in todo:
            rc, _ = check(case)
            if rc:
                return rc
        return 0
    with ThreadPoolExecutor(args.jobs) as pool:
        pending = [pool.submit(check, case) for case in todo]
        for future in pending:
            rc, report = future.result()
            for text, file in report:
                print(text, file=file, flush=True)
            if rc:
                # Stop at the first failing case. Cases already started run to completion.
                for later in pending:
                    later.cancel()
                return rc
    return 0


if __name__ == "__main__":
    sys.exit(main())
