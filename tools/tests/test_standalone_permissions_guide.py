import os
from pathlib import Path
import plistlib
import subprocess
import sys
import tempfile
import unittest


SCRIPT = Path(__file__).resolve().parents[1] / "open_standalone_permissions.command"
BUNDLE_ID = "com.inkorange.naturalkana.helper.standalone"


@unittest.skipUnless(sys.platform == "darwin", "The permissions guide requires macOS and zsh")
class StandalonePermissionsGuideTests(unittest.TestCase):
    def setUp(self):
        self.temporary = tempfile.TemporaryDirectory()
        self.addCleanup(self.temporary.cleanup)
        self.root = Path(self.temporary.name).resolve()
        self.tools = self.root / "guarded-tools"
        self.tools.mkdir()
        self.tool_log = self.root / "unexpected-tools.txt"
        # A dry run or help request must never reach these tools. In particular,
        # a mistaken bare `open` cannot open a real application during a test.
        for tool in ["open", "tccutil", "codesign", "security", "osascript", "sudo", "defaults", "launchctl", "killall", "pkill"]:
            stub = self.tools / tool
            stub.write_text(
                '#!/bin/sh\nprintf "%s\\n" "${0##*/}" >> "$STANDALONE_GUIDE_TOOL_LOG"\nexit 91\n',
                encoding="utf-8",
            )
            stub.chmod(0o755)
        self.env = os.environ.copy()
        self.env["PATH"] = str(self.tools) + ":/usr/bin:/bin:/usr/sbin:/sbin"
        self.env["STANDALONE_GUIDE_TOOL_LOG"] = str(self.tool_log)

    def app_fixture(self, name="NaturalKana Helper.app", bundle_id=BUNDLE_ID):
        app = self.root / name
        contents = app / "Contents"
        contents.mkdir(parents=True)
        info = {"CFBundleShortVersionString": "9.8.7", "CFBundleVersion": "123"}
        if bundle_id is not None:
            info["CFBundleIdentifier"] = bundle_id
        (contents / "Info.plist").write_bytes(plistlib.dumps(info))
        (contents / "do-not-change.txt").write_text("Fixture content must be preserved.\n", encoding="utf-8")
        # Deliberately no executable: these tests only inspect app metadata.
        return app

    def snapshot(self, app):
        result = {}
        for path in [app] + sorted(app.rglob("*")):
            metadata = path.stat()
            result[str(path.relative_to(app))] = (
                metadata.st_mode,
                metadata.st_mtime_ns,
                path.read_bytes() if path.is_file() else None,
            )
        return result

    def run_guide(self, *arguments, cwd=None):
        self.assertTrue("--dry-run" in arguments or "--help" in arguments)
        self.assertTrue(SCRIPT.is_file(), "The permissions guide script must exist")
        result = subprocess.run(
            ["/bin/zsh", "-f", str(SCRIPT), *map(str, arguments)],
            cwd=cwd or self.root,
            env=self.env,
            text=True,
            capture_output=True,
            timeout=15,
            check=False,
        )
        calls = self.tool_log.read_text(encoding="utf-8") if self.tool_log.exists() else ""
        self.assertEqual(calls, "", "Help and dry runs must not invoke system-changing tools")
        return result

    def assert_dry_run_succeeded(self, result, app):
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn("DRY RUN", result.stdout)
        self.assertIn("9.8.7", result.stdout)
        self.assertIn(str(app.resolve()), result.stdout)
        for claim in [
            "Helper permissions are restored",
            "Helper permission has been granted",
            "Helper 已获得权限",
            "Helper 权限已恢复",
            "已成功恢复 Helper 权限",
        ]:
            self.assertNotIn(claim.casefold(), result.stdout.casefold())

    def test_help_needs_no_app_or_system_tools(self):
        # Help should return before app discovery or metadata-tool calls.
        for tool in ["plutil", "python3", "xcrun", "mdls", "stat"]:
            (self.tools / tool).write_bytes((self.tools / "open").read_bytes())
            (self.tools / tool).chmod(0o755)
        result = self.run_guide("--help")
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn("--app", result.stdout)
        self.assertIn("--dry-run", result.stdout)

    def test_explicit_app_with_spaces_is_inspected_without_changes(self):
        app = self.app_fixture("folder with spaces/NaturalKana Helper.app")
        before = self.snapshot(app)
        result = self.run_guide("--dry-run", "--app", str(app))
        self.assert_dry_run_succeeded(result, app)
        self.assertEqual(self.snapshot(app), before)

    def test_relative_app_path_is_resolved_from_working_directory(self):
        app = self.app_fixture("relative parent/NaturalKana Helper.app")
        before = self.snapshot(app)
        result = self.run_guide("--app", str(app.relative_to(self.root)), "--dry-run", cwd=self.root)
        self.assert_dry_run_succeeded(result, app)
        self.assertEqual(self.snapshot(app), before)

    def test_missing_app_or_info_plist_is_rejected(self):
        empty_app = self.root / "No Metadata.app"
        empty_app.mkdir()
        plain_file = self.root / "Not A Directory.app"
        plain_file.write_text("not an application directory", encoding="utf-8")
        for app in [self.root / "Missing.app", empty_app, plain_file]:
            with self.subTest(app=app.name):
                result = self.run_guide("--dry-run", "--app", str(app))
                self.assertEqual(result.returncode, 1, result.stdout + result.stderr)
                self.assertTrue((result.stdout + result.stderr).strip())

    def test_wrong_or_missing_bundle_identifier_is_rejected_without_changes(self):
        for bundle_id in ["com.example.unrelated", None]:
            with self.subTest(bundle_id=bundle_id):
                app = self.app_fixture(f"identifier-{bundle_id}.app", bundle_id=bundle_id)
                before = self.snapshot(app)
                result = self.run_guide("--dry-run", "--app", str(app))
                self.assertEqual(result.returncode, 1, result.stdout + result.stderr)
                self.assertEqual(self.snapshot(app), before)

    def test_malformed_plist_is_rejected_without_changes(self):
        app = self.app_fixture()
        (app / "Contents/Info.plist").write_bytes(b"This is not a property list.\n")
        before = self.snapshot(app)
        result = self.run_guide("--dry-run", "--app", str(app))
        self.assertEqual(result.returncode, 1, result.stdout + result.stderr)
        self.assertEqual(self.snapshot(app), before)

    def test_invalid_arguments_return_usage_error(self):
        for arguments in [
            ("--dry-run", "--unknown-option"),
            ("--dry-run", "--app"),
            ("--dry-run", "unexpected-positional-argument"),
        ]:
            with self.subTest(arguments=arguments):
                result = self.run_guide(*arguments)
                self.assertEqual(result.returncode, 2, result.stdout + result.stderr)
                self.assertTrue((result.stdout + result.stderr).strip())


if __name__ == "__main__":
    unittest.main()
