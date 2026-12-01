"""Unit tests for Tools/apple-release.py (no network, no credentials)."""
import base64
import datetime as dt
import hashlib
import importlib.util
import os
from pathlib import Path
import subprocess
import tempfile
import unittest

spec = importlib.util.spec_from_file_location("release", Path(__file__).parent.parent / "Tools" / "apple-release.py")
release = importlib.util.module_from_spec(spec)
spec.loader.exec_module(release)

TEAM = "KY3DU2D7QL"
NOW = dt.datetime(2026, 12, 1)


def store_profile(**changes):
    profile = {
        "TeamIdentifier": [TEAM], "UUID": "12345678-1234-1234-1234-123456789ABC",
        "ExpirationDate": dt.datetime(2027, 12, 1),
        "Entitlements": {"application-identifier": f"{TEAM}.{release.BUNDLE}", "beta-reports-active": True,
                         "get-task-allow": False},
    }
    entitlements = changes.pop("Entitlements", {})
    profile.update(changes)
    profile["Entitlements"].update(entitlements)
    return profile


class ProfileValidation(unittest.TestCase):
    def test_accepts_app_store_profile(self):
        release.validate_profile(store_profile(), release.BUNDLE, TEAM, NOW)

    def test_rejects_other_team_app_expired_and_development(self):
        cases = [store_profile(TeamIdentifier=["OTHER"]),
                 store_profile(Entitlements={"application-identifier": f"{TEAM}.com.jasonmiller.dots"}),
                 store_profile(ExpirationDate=dt.datetime(2026, 11, 30)),
                 store_profile(ProvisionedDevices=["abc"]),
                 store_profile(Entitlements={"get-task-allow": True}),
                 store_profile(Entitlements={"beta-reports-active": False}),
                 store_profile(UUID="not-a-uuid")]
        for profile in cases:
            with self.assertRaises(ValueError):
                release.validate_profile(profile, release.BUNDLE, TEAM, NOW)


class Signatures(unittest.TestCase):
    def test_der_to_jose_pads_and_strips(self):
        r = b"\x00" + b"\x80" + b"\x01" * 31      # 33 bytes with a sign byte
        s = b"\x7f" * 30                         # 30 bytes, needs left padding
        der = b"\x30" + bytes([4 + len(r) + len(s)]) + b"\x02" + bytes([len(r)]) + r + b"\x02" + bytes([len(s)]) + s
        jose = release.jose_signature(der)
        self.assertEqual(len(jose), 64)
        self.assertEqual(jose[:32], r[1:])
        self.assertEqual(jose[32:], b"\x00\x00" + s)

    def test_rejects_garbage(self):
        for bad in [b"", b"\x31\x02\x02\x00", b"\x30\x06\x02\x01\x01\x02\x02\x01"]:
            with self.assertRaises(ValueError):
                release.jose_signature(bad)

    def test_real_openssl_signature_converts(self):
        with tempfile.TemporaryDirectory() as tmp:
            key = Path(tmp) / "k.pem"
            subprocess.run(["openssl", "ecparam", "-name", "prime256v1", "-genkey", "-noout", "-out", str(key)], check=True)
            der = subprocess.run(["openssl", "dgst", "-sha256", "-sign", str(key)], input=b"hello", capture_output=True, check=True).stdout
            self.assertEqual(len(release.jose_signature(der)), 64)


class Numbers(unittest.TestCase):
    def test_next_build(self):
        self.assertEqual(release.next_build([]), "1")
        self.assertEqual(release.next_build(["1", "3", "2.1", "beta"]), "4")
        with self.assertRaises(ValueError):
            release.next_build(["9999"])


class Selection(unittest.TestCase):
    def test_exact_bundle_ignores_prefix_matches(self):
        rows = [{"id": "a", "attributes": {"identifier": release.BUNDLE + ".Widget"}},
                {"id": "b", "attributes": {"identifier": release.BUNDLE}}]
        self.assertEqual(release.exact_bundle(rows, release.BUNDLE)["id"], "b")
        self.assertIsNone(release.exact_bundle(rows[:1], release.BUNDLE))

    def test_certificate_matched_by_content(self):
        der = b"certificate-bytes"
        rows = [{"id": "x", "attributes": {"certificateContent": base64.b64encode(b"other").decode()}},
                {"id": "y", "attributes": {"certificateContent": base64.b64encode(der).decode()}},
                {"id": "z", "attributes": {}}]
        self.assertEqual(release.matching_certificate(rows, hashlib.sha256(der).digest())["id"], "y")
        self.assertIsNone(release.matching_certificate(rows, hashlib.sha256(b"none").digest()))

    def test_profile_reuse_rules(self):
        now = dt.datetime(2026, 12, 1, tzinfo=dt.timezone.utc)

        def row(id, state="ACTIVE", kind="IOS_APP_STORE", bundle="B", certs=("C",), expires="2027-06-01T00:00:00.000+00:00"):
            return {"id": id, "attributes": {"profileState": state, "profileType": kind, "expirationDate": expires},
                    "relationships": {"bundleId": {"data": {"id": bundle}},
                                      "certificates": {"data": [{"id": c} for c in certs]}}}
        rows = [row("invalid", state="INVALID"), row("dev", kind="IOS_APP_DEVELOPMENT"), row("other-app", bundle="X"),
                row("old-cert", certs=("OLD",)), row("expiring", expires="2026-12-03T00:00:00.000+00:00"), row("good")]
        self.assertEqual(release.usable_profile(rows, "B", "C", now)["id"], "good")
        self.assertIsNone(release.usable_profile(rows[:-1], "B", "C", now))


class Secrets(unittest.TestCase):
    def test_missing_secrets_are_named(self):
        saved = {k: os.environ.pop(k, None) for k in release.SECRETS}
        try:
            with self.assertRaises(release.SetupNeeded) as caught:
                release.prepare()
            for name in release.SECRETS:
                self.assertIn(name, str(caught.exception))
        finally:
            for k, v in saved.items():
                if v is not None:
                    os.environ[k] = v


if __name__ == "__main__":
    unittest.main()
