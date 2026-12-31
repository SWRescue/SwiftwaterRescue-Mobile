"""Tests zu version.py und ios_signieren.py: python3 -m unittest discover -s tool -p "*_test.py"."""
import unittest

import ios_signieren
import version


class Version(unittest.TestCase):
    def test_testversion_folgt_auf_die_veroeffentlichte(self):
        self.assertEqual(version.testversion("2.0.0\n", []), "2.0.0")
        self.assertEqual(version.testversion("2.0.0", ["v2.0.0"]), "2.0.1")
        self.assertEqual(version.testversion("2.0.0", ["v2.9.0", "v2.10.0"]), "2.10.1")
        self.assertEqual(version.testversion("2.1.0", ["v2.0.3"]), "2.1.0")

    def test_nummern_steigen_und_sind_nie_doppelt(self):
        n = version.nummer
        folge = [
            n(version.BASIS, 150, 0, False),  # Test-Build
            n(version.BASIS, 150, 0, True),  # Release desselben Commits
            n(version.BASIS, 151, 0, False),  # Push während des Release, noch ohne Tag
            n(version.BASIS, 151, 1, False),
            n(version.BASIS, 151, 1, True),
            n(version.BASIS, 151, 2, True),  # zweites Release ohne neuen Commit
        ]
        self.assertEqual(folge, sorted(set(folge)))
        self.assertGreater(folge[0], 611212333)

    def test_ungueltige_version(self):
        with self.assertRaises(SystemExit):
            version.zahlen("2.0")


class Signieren(unittest.TestCase):
    def profil(self, **mehr):
        return {
            "Name": "SWR",
            "TeamIdentifier": ["TEAM123456"],
            "Entitlements": {"application-identifier": f"TEAM123456.{ios_signieren.APP}", "aps-environment": "production"},
            **mehr,
        }

    def test_passendes_profil(self):
        self.assertEqual(ios_signieren.pruefen(self.profil(), "TEAM123456", ios_signieren.APP, {"aps-environment"}), [])

    def test_fehler_werden_genannt(self):
        fehler = ios_signieren.pruefen(self.profil(ProvisionedDevices=["x"]), "ANDERES", ios_signieren.EINSATZ, {"nfc"})
        self.assertEqual(len(fehler), 4)

    def test_beide_ziele_im_projekt(self):
        projekt = ios_signieren.PROJEKT.read_text(encoding="utf-8")
        for kennung in (ios_signieren.APP, ios_signieren.EINSATZ):
            projekt = ios_signieren.eintragen(projekt, "TEAM123456", kennung, "SWR")
        self.assertEqual(projekt.count("PROVISIONING_PROFILE_SPECIFIER"), 6)


if __name__ == "__main__":
    unittest.main()
