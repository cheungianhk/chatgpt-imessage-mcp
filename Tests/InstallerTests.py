"""Exercise installer rejection paths without downloading or installing an app."""
import hashlib
import json
import os
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest


class InstallerTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory(prefix="imessage-installer-tests-")
        self.addCleanup(self.temp.cleanup)
        self.root = Path(self.temp.name)
        self.bin = self.root / "bin"
        self.bin.mkdir()
        self.log = self.root / "commands.jsonl"
        self.installer = Path(__file__).resolve().parents[1] / "install.sh"
        self.env = dict(os.environ)
        for key in list(self.env):
            if key.startswith("IMESSAGE_MCP_"):
                del self.env[key]
        self.env.update({
            "PATH": str(self.bin) + os.pathsep + os.defpath,
            "HOME": str(self.root),
            "TEST_LOG": str(self.log),
            "IMESSAGE_MCP_VERSION": "1.2.3",
            "IMESSAGE_MCP_SHA256": hashlib.sha256(b"synthetic disk image").hexdigest(),
            "IMESSAGE_MCP_EXPECTED_TEAM_ID": "ABC123DE45",
            "TEST_CODESIGN_EXIT": "0",
            "TEST_SPCTL_EXIT": "1",
        })
        # Neither codesign nor Gatekeeper are bypassed in the installer. These
        # stand-ins let us verify rejection ordering without touching real apps.
        mock = '''import json, os, pathlib, sys
name = pathlib.Path(sys.argv[0]).name
args = sys.argv[1:]
with open(os.environ["TEST_LOG"], "a") as log:
    log.write(json.dumps([name] + args) + "\\n")
if name == "uname":
    print("Darwin")
elif name == "curl":
    pathlib.Path(args[args.index("-o") + 1]).write_bytes(b"synthetic disk image")
elif name == "codesign":
    sys.exit(int(os.environ["TEST_CODESIGN_EXIT"]))
elif name == "spctl":
    sys.exit(int(os.environ["TEST_SPCTL_EXIT"]))
elif name == "ditto":
    sys.exit("Unexpected installation attempt")
'''
        for name in ["uname", "curl", "hdiutil", "codesign", "spctl", "ditto"]:
            file = self.bin / name
            file.write_text("#!" + sys.executable + "\n" + mock)
            file.chmod(0o700)

    def run_installer(self):
        result = subprocess.run(["/bin/sh", str(self.installer)], env=self.env,
                                capture_output=True, text=True, timeout=15)
        self.assertNotEqual(result.returncode, 0)
        commands = [json.loads(line) for line in self.log.read_text().splitlines()] if self.log.exists() else []
        self.assertNotIn("ditto", [cmd[0] for cmd in commands])
        return result, commands

    def test_missing_trusted_inputs_stops_before_download(self):
        for key in ["IMESSAGE_MCP_VERSION", "IMESSAGE_MCP_SHA256", "IMESSAGE_MCP_EXPECTED_TEAM_ID"]:
            saved = self.env.pop(key)
            result, commands = self.run_installer()
            self.assertIn(key, result.stderr)
            self.assertNotIn("curl", [cmd[0] for cmd in commands])
            self.env[key] = saved

    def test_version_cannot_inject_a_url_or_shell_expression(self):
        self.env["IMESSAGE_MCP_VERSION"] = "../latest/$(touch unwanted)"
        _, commands = self.run_installer()
        self.assertNotIn("curl", [cmd[0] for cmd in commands])

    def test_multiline_trust_values_are_rejected(self):
        for key in ["IMESSAGE_MCP_VERSION", "IMESSAGE_MCP_SHA256", "IMESSAGE_MCP_EXPECTED_TEAM_ID"]:
            saved = self.env[key]
            self.env[key] = saved + "\nuntrusted second line"
            _, commands = self.run_installer()
            self.assertNotIn("curl", [cmd[0] for cmd in commands])
            self.env[key] = saved

    def test_checksum_failure_stops_before_mount_or_execution(self):
        self.env["IMESSAGE_MCP_SHA256"] = "0" * 64
        result, commands = self.run_installer()
        self.assertIn("checksum mismatch", result.stderr)
        self.assertFalse(any(cmd[:2] == ["hdiutil", "attach"] for cmd in commands))
        self.assertNotIn("codesign", [cmd[0] for cmd in commands])

    def test_signer_failure_stops_before_gatekeeper_or_install(self):
        self.env["TEST_CODESIGN_EXIT"] = "1"
        _, commands = self.run_installer()
        self.assertIn("codesign", [cmd[0] for cmd in commands])
        self.assertNotIn("spctl", [cmd[0] for cmd in commands])

    def test_gatekeeper_failure_stops_install_and_checks_are_pinned(self):
        _, commands = self.run_installer()
        download = next(cmd for cmd in commands if cmd[0] == "curl")
        self.assertIn("https://github.com/cheungianhk/chatgpt-imessage-mcp/releases/download/v1.2.3/iMessage-MCP.dmg", download)
        self.assertIn("--proto-redir", download)
        signature = next(cmd for cmd in commands if cmd[0] == "codesign")
        requirement = signature[signature.index("-R") + 1]
        self.assertIn('certificate leaf[subject.OU] = "ABC123DE45"', requirement)
        self.assertIn('identifier "com.shivgodhia.imessage-mcp"', requirement)
        self.assertIn("spctl", [cmd[0] for cmd in commands])


if __name__ == "__main__":
    unittest.main()
