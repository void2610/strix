"""Synthetic profiles only; no signing key, network, or account is needed."""
import datetime as dt
import hashlib
from pathlib import Path
import runpy
import unittest

signing = runpy.run_path(Path(__file__).with_name("testflight-signing.py"))
BUNDLES = signing["BUNDLES"]
TEAM = "8MDSKG4HM9"
CERT_BYTES = b"fixture-only"
CERT = hashlib.sha1(CERT_BYTES).hexdigest().upper()
UUIDS = ["00000000-0000-4000-8000-000000000001", "00000000-0000-4000-8000-000000000002"]
NOW = dt.datetime(2026, 12, 17)


def profile(bundle, uuid):
    return {
        "UUID": uuid,
        "Platform": ["iOS", "xrOS", "visionOS"],
        "TeamIdentifier": [TEAM],
        "ApplicationIdentifierPrefix": [TEAM],
        "ExpirationDate": NOW + dt.timedelta(days=1),
        "DeveloperCertificates": [CERT_BYTES],
        "Entitlements": {
            "application-identifier": f"{TEAM}.{bundle}",
            "com.apple.developer.team-identifier": TEAM,
            "get-task-allow": False,
            "beta-reports-active": True,
        },
    }


class TestSigning(unittest.TestCase):
    def test_manual_internal_only_export_is_exact(self):
        ids = [
            signing["validate_profile"](profile(bundle, uuid), bundle, TEAM, CERT, NOW)
            for bundle, uuid in zip(BUNDLES, UUIDS)
        ]
        options = signing["export_options"](TEAM, CERT, ids)
        self.assertEqual(options["provisioningProfiles"], dict(zip(BUNDLES, UUIDS)))
        self.assertEqual(options["signingStyle"], "manual")
        self.assertEqual(options["signingCertificate"], CERT)
        self.assertEqual(options["destination"], "export")
        self.assertIs(options["testFlightInternalTestingOnly"], True)

    def test_rejects_swapped_profiles(self):
        with self.assertRaisesRegex(ValueError, "application identifier"):
            signing["validate_profile"](profile(BUNDLES[0], UUIDS[0]), BUNDLES[1], TEAM, CERT, NOW)

    def test_rejects_wrong_cert_expired_uuid_platform_and_team(self):
        for key, value, reason in [
            ("DeveloperCertificates", [b"wrong"], "certificate"),
            ("ExpirationDate", NOW, "expired"),
            ("UUID", "../../bad", "UUID"),
            ("Platform", ["OSX"], "iOS"),
            ("TeamIdentifier", ["OTHER"], "team"),
        ]:
            with self.subTest(key=key), self.assertRaisesRegex(ValueError, reason):
                source = profile(BUNDLES[0], UUIDS[0])
                source[key] = value
                signing["validate_profile"](source, BUNDLES[0], TEAM, CERT, NOW)

    def test_rejects_debug_wildcard_ad_hoc_and_enterprise(self):
        for key, value in [("get-task-allow", True), ("application-identifier", f"{TEAM}.*"),
                           ("ProvisionedDevices", []), ("ProvisionsAllDevices", True)]:
            with self.subTest(key=key), self.assertRaises(ValueError):
                source = profile(BUNDLES[0], UUIDS[0])
                container = source["Entitlements"] if key in source["Entitlements"] else source
                container[key] = value
                signing["validate_profile"](source, BUNDLES[0], TEAM, CERT, NOW)

    def test_rejects_duplicate_uuid(self):
        with self.assertRaisesRegex(ValueError, "distinct"):
            signing["export_options"](TEAM, CERT, [UUIDS[0], UUIDS[0].upper()])


if __name__ == "__main__":
    unittest.main()
