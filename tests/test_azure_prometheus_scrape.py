"""Plan the Azure root with mock providers to check the pod scrape job covers the namespaces Flink jobs run in."""
import os
from pathlib import Path
import shutil
import subprocess
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[1]
TF = os.environ.get("TERRAFORM", "terraform")
# Kept outside the root, like the other Azure root tests: OpenTofu loads every file in a
# root's tests/ on init.
TEST = (Path(__file__).parent / "azure_prometheus_scrape.tftest.hcl").read_text()


class AzurePrometheusScrapeTest(unittest.TestCase):
    def test_azure_root(self):
        with tempfile.TemporaryDirectory() as directory:
            path = Path(directory)
            for name in ("azure", "modules", "charts"):
                shutil.copytree(ROOT / name, path / name, ignore=shutil.ignore_patterns(".terraform*"))
            shutil.copy(ROOT / "images.json", path)
            root = path / "azure/zipline-orchestration"
            (root / "backend.tf").unlink()
            (root / "tests").mkdir(exist_ok=True)
            (root / "tests/prometheus_scrape.tftest.hcl").write_text(TEST)
            init = [TF, "init", "-backend=false", "-input=false", "-no-color"]
            cache = ROOT / "azure/zipline-orchestration/.terraform/providers"
            if cache.is_dir():
                init.append(f"-plugin-dir={cache}")
            result = subprocess.run(init, cwd=root, capture_output=True, text=True)
            self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
            result = subprocess.run([TF, "test", "-no-color", "-filter=tests/prometheus_scrape.tftest.hcl"], cwd=root, capture_output=True, text=True)
            self.assertEqual(result.returncode, 0, result.stdout + result.stderr)


if __name__ == "__main__":
    unittest.main()
