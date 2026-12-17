#!/usr/bin/env python3
"""Install one skill. Existing installations and saved progress are never replaced."""
from pathlib import Path
import argparse, sys, os, shutil, re

parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument("course", help="Example: FNCE30001")
parser.add_argument(
    "--destination",
    type=Path,
    default=Path(os.environ.get("CODEX_HOME", Path.home() / ".codex")) / "skills",
)
parser.add_argument(
    "--check", action="store_true", help="Show the planned installation without writing"
)
args = parser.parse_args()
name = "h1-" + args.course.strip().lower()
if not re.fullmatch(r"h1-[a-z]{4}[0-9]{5}", name):
    sys.exit("Expected a course code such as FNCE30001")
root = Path(__file__).resolve().parent
src = (root / "skills" if (root / "skills").is_dir() else root) / name
dst = args.destination.expanduser() / name
if not (src / "SKILL.md").is_file():
    sys.exit("This folder does not contain " + name)
if dst.exists() or dst.is_symlink():
    sys.exit("Already installed. Nothing changed at " + str(dst))
if src.is_symlink() or any(p.is_symlink() for p in src.rglob("*")):
    sys.exit("Unexpected symbolic link")
if src in dst.resolve().parents:
    sys.exit("Choose a destination outside the source package")
if args.check:
    print(src, "→", dst)
else:
    dst.parent.mkdir(parents=True, exist_ok=True)
    shutil.copytree(src, dst)
    print("Installed", dst)
