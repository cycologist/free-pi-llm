"""Contract tests for the curated data and targets.

Run: python3 -m unittest discover -s tests -v
"""

from __future__ import annotations

import json
import subprocess
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent


class DataContract(unittest.TestCase):
    @classmethod
    def setUpClass(cls) -> None:
        cls.agents = json.loads((ROOT / "data" / "agents.json").read_text(encoding="utf-8"))
        cls.models = json.loads((ROOT / "data" / "models.json").read_text(encoding="utf-8"))
        cls.targets = json.loads((ROOT / "config" / "targets.json").read_text(encoding="utf-8"))

    def test_agent_scores_are_in_range(self) -> None:
        for agent in self.agents["agents"]:
            compat = agent["compatibility"]
            self.assertGreaterEqual(compat["score"], 0, agent["id"])
            self.assertLessEqual(compat["score"], 100, agent["id"])
            parts = sum(compat[k] for k in ("abi", "discovery", "ui", "evidence", "maturity"))
            self.assertEqual(parts, compat["score"], f"{agent['id']} component sum")

    def test_agent_components_fit_maxima(self) -> None:
        maxima = self.agents["scoring"]["components"]
        for agent in self.agents["agents"]:
            compat = agent["compatibility"]
            for key in ("abi", "discovery", "ui", "evidence", "maturity"):
                self.assertLessEqual(compat[key], maxima[key]["max"], f"{agent['id']} {key}")

    def test_recommendations_exist(self) -> None:
        ids = {a["id"] for a in self.agents["agents"]}
        for key, value in self.agents["recommendations"].items():
            if key == "notes":
                continue
            self.assertIn(value, ids, f"recommendation {key} -> {value}")

    def test_targets_have_unique_ids(self) -> None:
        gh_ids = [t["id"] for t in self.targets["github"]]
        hf_ids = [t["id"] for t in self.targets["huggingface"]]
        self.assertEqual(len(gh_ids), len(set(gh_ids)))
        self.assertEqual(len(hf_ids), len(set(hf_ids)))

    def test_hf_curated_ids_exist(self) -> None:
        enc_ids = {e["id"] for e in self.models["encodings"]}
        for target in self.targets["huggingface"]:
            cid = target.get("curated_id")
            if cid:
                self.assertIn(cid, enc_ids, f"{target['id']} -> {cid}")

    def test_profiles_reference_known_encodings(self) -> None:
        enc_ids = {e["id"] for e in self.models["encodings"]}
        for group in self.models["profiles"].values():
            for name, profile in group.items():
                self.assertIn(profile["encoding"], enc_ids, name)
                self.assertGreater(profile["resident_gb"], 0, name)
                self.assertGreater(profile["download_gb"], 0, name)

    def test_engram_table_is_ordered(self) -> None:
        sizes = [e["size_gb"] for e in self.models["engram_table"]]
        self.assertEqual(sizes, sorted(sizes, reverse=True))

    def test_install_script_syntax(self) -> None:
        for script in ("scripts/install.sh", "scripts/verify.sh"):
            result = subprocess.run(
                ["bash", "-n", str(ROOT / script)],
                capture_output=True,
                text=True,
                check=False,
            )
            self.assertEqual(result.returncode, 0, result.stderr)


if __name__ == "__main__":
    unittest.main()
