#!/usr/bin/env python3
"""Manuelle Signatur für den Store-Build (.github/workflows/store-ios.yml).

Prüft, ob die Provisioning-Profile zur App und zu ihren Berechtigungen passen, trägt sie in das Xcode-Projekt des Laufs
ein (nie einchecken) und schreibt die Exportoptionen für «flutter build ipa».

  python3 tool/ios_signieren.py TEAM app.plist einsatz.plist export.plist
"""
import pathlib
import plistlib
import sys

WURZEL = pathlib.Path(__file__).resolve().parents[1]
PROJEKT = WURZEL / "ios" / "Runner.xcodeproj" / "project.pbxproj"
BERECHTIGUNGEN = WURZEL / "ios" / "Runner" / "Runner.entitlements"
APP = "ch.swiftwaterrescue.app"
EINSATZ = APP + ".Einsatz"


def pruefen(profil: dict, team: str, kennung: str, noetig: set[str]) -> list[str]:
    name = profil["Name"]
    rechte = profil["Entitlements"]
    fehler = []
    if team not in profil["TeamIdentifier"]:
        fehler.append(f"Profil «{name}» gehört nicht zum Team aus IOS_TEAM_ID.")
    if rechte.get("application-identifier", "").partition(".")[2] != kennung:
        fehler.append(f"Profil «{name}» gilt nicht für {kennung}.")
    if "ProvisionedDevices" in profil or profil.get("ProvisionsAllDevices"):
        fehler.append(f"Profil «{name}» ist nicht vom Typ «App Store Connect».")
    fehlt = sorted(noetig - set(rechte))
    if fehlt:
        fehler.append(f"Profil «{name}» ohne {', '.join(fehlt)}: Fähigkeit bei der App-ID einschalten und Profil neu erstellen.")
    return fehler


def eintragen(projekt: str, team: str, kennung: str, profil: str) -> str:
    zeile = f"PRODUCT_BUNDLE_IDENTIFIER = {kennung};"
    if projekt.count(zeile) != 3:  # Debug, Release, Profile
        raise SystemExit(f"::error::{kennung} steht nicht genau dreimal in project.pbxproj")
    return projekt.replace(
        zeile,
        f'{zeile} CODE_SIGN_STYLE = Manual; DEVELOPMENT_TEAM = {team}; PROVISIONING_PROFILE_SPECIFIER = "{profil}"; '
        '"CODE_SIGN_IDENTITY[sdk=iphoneos*]" = "iPhone Distribution";',
    )


def main(team: str, app: str, einsatz: str, export: str) -> int:
    profile = {k: plistlib.loads(pathlib.Path(p).read_bytes()) for k, p in ((APP, app), (EINSATZ, einsatz))}
    noetig = {APP: set(plistlib.loads(BERECHTIGUNGEN.read_bytes())), EINSATZ: set()}
    fehler = [f for k, p in profile.items() for f in pruefen(p, team, k, noetig[k])]
    if fehler:
        for f in fehler:
            print(f"::error::{f}")
        return 1

    projekt = PROJEKT.read_text(encoding="utf-8")
    for kennung, profil in profile.items():
        projekt = eintragen(projekt, team, kennung, profil["Name"])
    PROJEKT.write_text(projekt, encoding="utf-8")
    pathlib.Path(export).write_bytes(plistlib.dumps({
        "method": "app-store-connect",
        "teamID": team,
        "signingStyle": "manual",
        "provisioningProfiles": {k: p["Name"] for k, p in profile.items()},
    }))
    return 0


if __name__ == "__main__":
    sys.exit(main(*sys.argv[1:]))
