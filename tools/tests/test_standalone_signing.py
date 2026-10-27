import importlib.util
import json
import os
from pathlib import Path
import stat
import subprocess
import sys
import tempfile
import unittest
from unittest.mock import patch

SCRIPT = Path(__file__).resolve().parents[1] / "standalone_signing.py"
spec = importlib.util.spec_from_file_location("standalone_signing", SCRIPT)
signing = importlib.util.module_from_spec(spec)
spec.loader.exec_module(signing)
FIRST = "A" * 40
SECOND = "B" * 40


class StandaloneSigningTests(unittest.TestCase):
    def setUp(self):
        self.folder = tempfile.TemporaryDirectory()
        self.addCleanup(self.folder.cleanup)
        self.root = Path(self.folder.name)

    def write_config(self, content):
        path = signing.config_path(self.root)
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_text(content, encoding="utf-8")
        return path

    def test_no_configuration_fails_closed(self):
        with self.assertRaises(signing.SigningError):
            signing.resolve_identity(self.root, {}, {FIRST})

    def test_pinned_identity_survives_other_valid_signers(self):
        self.write_config(json.dumps({"identity_sha1": FIRST.lower()}))
        self.assertEqual(signing.resolve_identity(self.root, {}, {FIRST, SECOND}), FIRST)

    def test_missing_pinned_identity_never_selects_another(self):
        self.write_config(json.dumps({"identity_sha1": FIRST}))
        with self.assertRaises(signing.SigningError):
            signing.resolve_identity(self.root, {}, {SECOND})

    def test_environment_override_is_explicit_and_validated(self):
        self.write_config(json.dumps({"identity_sha1": FIRST}))
        self.assertEqual(signing.resolve_identity(self.root, {signing.IDENTITY_ENV: SECOND.lower()}, {SECOND}), SECOND)
        with self.assertRaises(signing.SigningError):
            signing.resolve_identity(self.root, {signing.IDENTITY_ENV: ""}, {FIRST})

    def test_ad_hoc_requires_explicit_override_and_no_keychain_query(self):
        self.write_config("broken JSON")
        with patch.object(signing, "available_identities", side_effect=AssertionError("unexpected keychain query")):
            self.assertEqual(signing.resolve_identity(self.root, {signing.IDENTITY_ENV: "-"}), "-")

    def test_names_and_shell_fragments_are_not_identity_fingerprints(self):
        for value in ["Local Signing", FIRST + " extra", "G" * 40, "$(command)", None, True, "", FIRST + "\n"]:
            with self.subTest(value=value), self.assertRaises(signing.SigningError):
                signing.fingerprint(value)

    def test_malformed_or_unknown_configuration_is_rejected(self):
        for content in ["broken", "[]", "null", "{}", '{"identity_sha1": null}', json.dumps({"identity_sha1": FIRST, "allow_adhoc": True})]:
            with self.subTest(content=content):
                self.write_config(content)
                with self.assertRaises(signing.SigningError):
                    signing.resolve_identity(self.root, {}, {FIRST})

    def test_configuration_pins_only_public_fingerprint(self):
        destination = signing.configure_identity(self.root, FIRST.lower(), {FIRST})
        self.assertEqual(json.loads(destination.read_text()), {"identity_sha1": FIRST})
        self.assertEqual(stat.S_IMODE(destination.stat().st_mode), 0o600)
        self.assertEqual(signing.resolve_identity(self.root, {}, {FIRST}), FIRST)

    def test_unavailable_identity_does_not_create_configuration(self):
        with self.assertRaises(signing.SigningError):
            signing.configure_identity(self.root, FIRST, {SECOND})
        self.assertFalse(signing.config_path(self.root).exists())

    def test_rotation_requires_explicit_replace(self):
        destination = signing.configure_identity(self.root, FIRST, {FIRST})
        before = destination.read_bytes()
        with self.assertRaises(signing.SigningError):
            signing.configure_identity(self.root, SECOND, {FIRST, SECOND})
        self.assertEqual(destination.read_bytes(), before)
        signing.configure_identity(self.root, SECOND, {FIRST, SECOND}, replace=True)
        self.assertEqual(json.loads(destination.read_text()), {"identity_sha1": SECOND})

    def test_symlink_does_not_overwrite_an_unrelated_file(self):
        other = self.root / "other.json"
        other.write_text(json.dumps({"identity_sha1": FIRST}))
        destination = signing.config_path(self.root)
        destination.parent.mkdir()
        destination.symlink_to(other)
        before = other.read_bytes()
        with self.assertRaises(signing.SigningError):
            signing.resolve_identity(self.root, {}, {FIRST})
        with self.assertRaises(signing.SigningError):
            signing.configure_identity(self.root, SECOND, {SECOND}, replace=True)
        self.assertEqual(other.read_bytes(), before)

    def test_metadata_parser_ignores_counts_and_invalid_rows(self):
        result = subprocess.CompletedProcess([], 0, stdout='  1) ' + FIRST + ' "Signer"\n  2) not-a-fingerprint "Bad"\n     1 valid identities found\n')
        with patch.object(signing.subprocess, "run", return_value=result) as run:
            self.assertEqual(signing.available_identities(), {FIRST})
        self.assertEqual(run.call_args[0][0], ["/usr/bin/security", "find-identity", "-v", "-p", "codesigning"])

    def test_query_failure_is_reported_without_fallback(self):
        with patch.object(signing.subprocess, "run", side_effect=OSError("unavailable")):
            with self.assertRaises(signing.SigningError):
                signing.available_identities()

    def test_cli_ad_hoc_is_opt_in_and_clean_on_stdout(self):
        environment = os.environ.copy()
        environment[signing.IDENTITY_ENV] = "-"
        result = subprocess.run([sys.executable, str(SCRIPT), "--root", str(self.root)], env=environment, capture_output=True, text=True)
        self.assertEqual(result.returncode, 0)
        self.assertEqual(result.stdout, "-\n")
        self.assertIn("Explicit ad hoc mode", result.stderr)


if __name__ == "__main__":
    unittest.main()
