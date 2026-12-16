"""Check that the hub gets the Spark submission retry settings from chart values."""

from pathlib import Path
import subprocess
import unittest

import yaml

CHART = Path(__file__).resolve().parents[1] / "charts/zipline-orchestration"


def hub_env(spark_defaults=None):
    values = {
        "global": {"customer_name": "test"},
        "database": {"host": "db.example.com"},
        "orchestration": {
            "hub": {"image": "ziplineai/hub", "verticleClass": "example.Hub"},
            "eval": {"image": "ziplineai/eval"},
        },
        "polaris": {"bootstrap": {"rbac": {"catalog": {"storage": {"type": "GCS"}}}}},
    }
    if spark_defaults is not None:
        values["compute"] = {"sparkDefaults": spark_defaults}
    result = subprocess.run(
        ["helm", "template", "test", str(CHART), "-f", "-"],
        input=yaml.safe_dump(values), text=True, capture_output=True, check=True,
    )
    for doc in yaml.safe_load_all(result.stdout):
        if doc and doc["kind"] == "Deployment" and doc["metadata"]["name"] == "zipline-orchestration-hub":
            env = doc["spec"]["template"]["spec"]["containers"][0]["env"]
            return {e["name"]: e.get("value") for e in env}
    raise AssertionError("hub Deployment not rendered")


class SparkSubmissionRetryTest(unittest.TestCase):
    def test_retries_are_on_by_default(self):
        env = hub_env()
        self.assertEqual(env["CRUCIBLE_SPARK_SUBMISSION_RETRIES"], "3")
        self.assertEqual(env["CRUCIBLE_SPARK_SUBMISSION_TIMEOUT_SECONDS"], "240")

    def test_retries_can_be_turned_off(self):
        env = hub_env({"submissionRetries": 0, "submissionTimeoutSeconds": 0})
        self.assertEqual(env["CRUCIBLE_SPARK_SUBMISSION_RETRIES"], "0")
        self.assertEqual(env["CRUCIBLE_SPARK_SUBMISSION_TIMEOUT_SECONDS"], "0")


if __name__ == "__main__":
    unittest.main()
