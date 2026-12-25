#!/usr/bin/env python3
"""Runs the smoke scenarios. `run.py` = all, `run.py T1.1 T1.2` = those.

Each scenario is named for its row in the plan's success criteria.
"""
import importlib, os, pkgutil, sys, time, traceback

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from harness import BINARY, Failure


def scenarios():
    found = {}
    here = os.path.dirname(os.path.abspath(__file__))
    for module in sorted(m.name for m in pkgutil.iter_modules([here]) if m.name.startswith("s")):
        loaded = importlib.import_module(module)
        for name in dir(loaded):
            if name.startswith("T") and callable(getattr(loaded, name)):
                found[name.replace("_", ".")] = getattr(loaded, name)
    return found


def main():
    if not os.path.exists(BINARY):
        sys.exit(f"No build at {BINARY}. Run ./build.sh first.")
    available = scenarios()
    wanted = sys.argv[1:] or sorted(available, key=lambda k: [x for x in k[1:].replace('r', '.5').split('.')])
    failed = 0
    for key in wanted:
        fn = available.get(key)
        if fn is None:
            print(f"?  {key}: no such scenario"); failed += 1; continue
        started = time.time()
        try:
            note = fn() or ""
            print(f"ok {key}: {fn.__doc__.strip().splitlines()[0]} [{note}] ({time.time()-started:.1f}s)")
        except Failure as why:
            failed += 1
            print(f"XX {key}: {fn.__doc__.strip().splitlines()[0]}\n     {why}")
        except Exception:
            failed += 1
            print(f"XX {key}: crashed\n{traceback.format_exc()}")
    print(f"\n{len(wanted) - failed}/{len(wanted)} passed")
    sys.exit(1 if failed else 0)


if __name__ == "__main__":
    main()
