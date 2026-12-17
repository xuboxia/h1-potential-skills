"""Keep standalone Python helpers and built-in progress labels in sync."""

from pathlib import Path
from shutil import copyfile

skills = Path(__file__).resolve().parent / "skills"
canonical = skills / "h1-fnce10002"
for skill in sorted(skills.glob("h1-*")):
    for filename in ("scripts/study.py", "scripts/languages.py", "references/ui.json"):
        source, target = canonical / filename, skill / filename
        if target != source and target.read_bytes() != source.read_bytes():
            copyfile(source, target)
            print(skill.name, filename)
