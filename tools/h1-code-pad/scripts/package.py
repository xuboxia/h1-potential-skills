#!/usr/bin/env python3
"""Build a source-only skill in a reproducible ZIP."""
import argparse, hashlib, plistlib, re, zipfile
from pathlib import Path

root = Path(__file__).resolve().parents[1]
files = [
    "LICENSE",
    "README.md",
    "SKILL.md",
    "agents/openai.yaml",
    "assets/Info.plist",
    "scripts/pad.sh",
    "scripts/package.py",
    "tests/main.swift",
    "tests/run.sh",
] + [
    "assets/Sources/" + name + ".swift"
    for name in (
        "BoardStore",
        "ChatDelivery",
        "ChatPicker",
        "ClaudeHandoff",
        "CodeEditor",
        "Panel",
        "QueueConnection",
        "main",
    )
]


def package(directory):
    directory.mkdir(exist_ok=True, parents=True)
    info = plistlib.loads((root / "assets/Info.plist").read_bytes())
    version = info["CFBundleShortVersionString"]
    if not re.fullmatch(r"\d+[.]\d+[.]\d+", version) or "Study" + "ThreadID" in info:
        raise ValueError("Check release identity")
    archive = directory / ("h1-code-pad-v" + version + ".zip")
    with zipfile.ZipFile(archive, "w") as output:
        for name in sorted(files):
            f = root / name
            if f.is_symlink() or root not in f.resolve().parents or not f.is_file():
                raise ValueError("Unsafe package source " + name)
            data = f.read_bytes()
            if re.search(
                rb"/Us[e]rs/|/ho[m]e/|[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}|StudyThr[e]adID|sk-l[i]ve-|ghp_[a-z0-9]{20,}",
                data,
                re.I,
            ):
                raise ValueError("Remove private configuration from " + name)
            data.decode("utf8")
            row = zipfile.ZipInfo("h1-code-pad/" + name, (2026, 12, 18, 0, 0, 0))
            row.create_system = 3
            row.external_attr = (0o100755 if name.endswith(".sh") else 0o100644) << 16
            output.writestr(row, data, compress_type=zipfile.ZIP_DEFLATED, compresslevel=9)
    with zipfile.ZipFile(archive) as release:
        if release.testzip() or len(release.namelist()) != len(files):
            raise ValueError("ZIP failed verification")
    sha = hashlib.sha256(archive.read_bytes()).hexdigest()
    line = sha + "  " + archive.name
    (directory / (archive.name + ".sha256")).write_text(line + "\n", encoding="utf8")
    print(line)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--out", required=True, type=Path)
    package(parser.parse_args().out)
