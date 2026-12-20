
import os
from pathlib import Path
import shutil
import subprocess
import tempfile
import unittest


class DownloadTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        self.root = Path(self.temp.name)
        self.bin = self.root / "bin"
        self.bin.mkdir()
        for command in ("dirname", "mktemp", "rm", "mv"):
            (self.bin / command).symlink_to(shutil.which(command))
        self.script = self.root / "download.sh"
        original = Path(__file__).resolve().parents[2] / "routing-engine/data/download_osm_extract.sh"
        self.script.write_bytes(original.read_bytes())
        self.target = self.root / "kazakhstan-latest.osm.pbf"
        self.target.write_bytes(b"retained fixture")
        self.record = self.root / "validator-arguments"
        self.write_command("curl", '''#!/bin/sh
while [ "$#" -gt 0 ]; do
  if [ "$1" = --output ]; then shift; output="$1"; fi
  shift
done
printf '%s' "$DOWNLOAD_PAYLOAD" > "$output"
exit "$DOWNLOAD_EXIT"
''')
        self.write_command("osmium", '''#!/bin/sh
printf '%s\n' "$@" > "$VALIDATOR_RECORD"
exit "$VALIDATOR_EXIT"
''')

    def write_command(self, name, body):
        command = self.bin / name
        command.write_text(body)
        command.chmod(0o755)

    def run_download(self, *, payload="synthetic payload", http_exit=0, validator_exit=0):
        env = dict(os.environ, PATH=str(self.bin), DOWNLOAD_PAYLOAD=payload,
                   DOWNLOAD_EXIT=str(http_exit), VALIDATOR_EXIT=str(validator_exit),
                   VALIDATOR_RECORD=str(self.record))
        return subprocess.run(["/bin/bash", str(self.script)], env=env, capture_output=True)

    def assert_retained(self):
        self.assertEqual(self.target.read_bytes(), b"retained fixture")
        self.assertEqual(list(self.root.glob(".kazakhstan-download.*")), [])

    def test_http_error_preserves_existing_and_removes_partial(self):
        self.assertNotEqual(self.run_download(payload="<html>404</html>", http_exit=22).returncode, 0)
        self.assertFalse(self.record.exists())
        self.assert_retained()

    def test_empty_response_preserves_existing(self):
        self.assertNotEqual(self.run_download(payload="").returncode, 0)
        self.assert_retained()

    def test_validator_rejects_html_or_truncated_payload(self):
        for payload in ("<html>error</html>", "truncated fixture"):
            with self.subTest(payload=payload):
                self.assertNotEqual(self.run_download(payload=payload, validator_exit=1).returncode, 0)
                self.assert_retained()
        arguments = self.record.read_text().splitlines()
        self.assertEqual(arguments[:3], ["fileinfo", "--input-format=pbf", "--extended"])

    def test_replacement_requires_mock_validation_success(self):
        self.assertEqual(self.run_download().returncode, 0)
        self.assertEqual(self.target.read_text(), "synthetic payload")
        self.assertEqual(list(self.root.glob(".kazakhstan-download.*")), [])

    def test_no_validator_refuses_before_network(self):
        (self.bin / "osmium").unlink()
        self.assertNotEqual(self.run_download().returncode, 0)
        self.assert_retained()


if __name__ == "__main__":
    unittest.main()
