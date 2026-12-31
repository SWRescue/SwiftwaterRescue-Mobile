#!/usr/bin/env python3
"""Version und Build-Nummer der App (.github/workflows/ci.yml), Ausgabe für GITHUB_OUTPUT.

Release: genau die übergebene Version. Sonst VERSION; ist diese Version schon veröffentlicht (Tag vX.Y.Z), die nächste
Patch-Version, denn App Store Connect nimmt zu einer veröffentlichten Version keine Builds mehr an.

Build-Nummer = BUILD_BASE + 2 × (Commits + Releases), beim Release + 1. So steigt sie mit jedem Commit und jedem Release,
und ein Test-Build und ein Release desselben Commits haben verschiedene Nummern (beide Stores lehnen doppelte ab).

  python3 tool/version.py [VERSION]     # Umgebung: BUILD_BASE; braucht die ganze Geschichte samt Tags
"""
import os
import pathlib
import re
import subprocess
import sys

WURZEL = pathlib.Path(__file__).resolve().parents[1]
MUSTER = re.compile(r"v?(\d+)\.(\d+)\.(\d+)")
# Über 611212333, der letzten Nummer der bisherigen App in den Stores. Nie verkleinern.
BASIS = 611213000


def zahlen(version: str) -> tuple[int, ...]:
    m = MUSTER.fullmatch(version.strip())
    if not m:
        raise SystemExit(f"::error::Ungültige Version «{version}»")
    return tuple(int(x) for x in m.groups())


def testversion(version: str, tags: list[str]) -> str:
    stand = zahlen(version)
    letzte = max((zahlen(t) for t in tags), default=None)
    if letzte and stand <= letzte:
        stand = (letzte[0], letzte[1], letzte[2] + 1)
    return ".".join(map(str, stand))


def nummer(basis: int, commits: int, releases: int, release: bool) -> int:
    return basis + 2 * (commits + releases) + (1 if release else 0)


def git(*args: str) -> str:
    return subprocess.run(["git", *args], cwd=WURZEL, check=True, capture_output=True, text=True).stdout


def main() -> int:
    release = sys.argv[1].strip() if len(sys.argv) > 1 else ""
    tags = [t for t in git("tag", "--list", "v*").split() if MUSTER.fullmatch(t)]
    if release:
        name = ".".join(map(str, zahlen(release)))
    else:
        name = testversion((WURZEL / "VERSION").read_text(encoding="utf-8"), tags)
    basis = int(os.environ.get("BUILD_BASE") or BASIS)
    print(f"name={name}")
    print(f"nummer={nummer(basis, int(git('rev-list', '--count', 'HEAD')), len(tags), bool(release))}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
