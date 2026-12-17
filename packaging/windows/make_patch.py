"""Generate a signed delta from the exact inventories of two staged R10 builds."""
import argparse
from pathlib import Path

from r10_update import create


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    for name in ("base", "target", "output"):
        parser.add_argument(name, type=Path)
    parser.add_argument("--private-key", required=True, type=Path)
    args = parser.parse_args()
    create(args.base, args.target, args.output, args.private_key)
