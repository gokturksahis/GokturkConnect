"""Read the newest release and validate the version history."""
from pathlib import Path
import re
import sys


def releases(text):
    sections = re.split(r"(?m)^## ", text)
    if sections[0].strip() or len(sections) < 2:
        raise ValueError("expected ## MAJOR.MINOR.PATCH (BUILD)")
    previous = None
    for section in sections[1:]:
        heading, _, notes = section.partition("\n")
        match = re.fullmatch(r"((?:0|[1-9][0-9]*)(?:\.(?:0|[1-9][0-9]*)){2}) \(([1-9][0-9]*)\)", heading)
        if not match or not notes.strip().startswith("- "):
            raise ValueError(f"invalid heading or missing change list: {heading!r}")
        version, build = match.groups()
        numbers = tuple(map(int, version.split(".")))
        if previous and (numbers >= previous[0] or int(build) != previous[1] - 1):
            raise ValueError("versions must descend and build numbers must be consecutive")
        previous = numbers, int(build)
        yield version, build, notes.strip()


if __name__ == "__main__":
    root = Path(__file__).resolve().parents[1]
    try:
        version, build, notes = list(releases((root / "version.txt").read_text(encoding="utf-8")))[0]
    except ValueError as error:
        sys.exit(f"version.txt: {error}")
    if len(sys.argv) == 2:
        Path(sys.argv[1]).write_text(notes + "\n", encoding="utf-8")
    print(version, build)
