"""Contract tests for the curated data and targets.

Run: python3 -m unittest discover -s tests -v
"""

from __future__ import annotations

import json
import os
import subprocess
import sys
import tempfile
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
        for script in (
            "scripts/install.sh",
            "scripts/verify.sh",
            "scripts/amd-uma.sh",
            "scripts/install-shifter.sh",
            "scripts/runtime.sh",
            "scripts/models.sh",
        ):
            result = subprocess.run(
                ["bash", "-n", str(ROOT / script)],
                capture_output=True,
                text=True,
                check=False,
            )
            self.assertEqual(result.returncode, 0, result.stderr)

    def test_new_docs_exist(self) -> None:
        for name in ("amd-uma.md", "shifter.md", "runtime.md", "models.md"):
            self.assertTrue((ROOT / "docs" / name).is_file(), name)

    def test_install_help_mentions_framework_stack(self) -> None:
        result = subprocess.run(
            ["bash", str(ROOT / "scripts" / "install.sh"), "--help"],
            capture_output=True,
            text=True,
            check=False,
        )
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn("--with-shifter", result.stdout)
        self.assertIn("--tune-uma", result.stdout)
        self.assertIn("--with-rust-pi", result.stdout)
        self.assertIn("rust-pi", result.stdout)
        self.assertIn("Engram-upgrade combos", result.stdout)

    def test_install_engram_upgrade_sizes_and_external_shard(self) -> None:
        cases = (("safe32", "42.2"), ("balanced32", "46.4"), ("q5_64", "49.6"))
        for profile, download in cases:
            with tempfile.TemporaryDirectory() as tmp:
                env = os.environ.copy()
                env["HOME"] = tmp
                result = subprocess.run(
                    [
                        "bash", str(ROOT / "scripts" / "install.sh"),
                        "--dry-run", "--profile", profile, "--engram", "q8",
                        "--model-dir", str(Path(tmp) / "models"),
                        "--no-config", "--skip-llama",
                    ],
                    capture_output=True, text=True, check=False, env=env,
                )
                self.assertEqual(result.returncode, 0, result.stderr)
                self.assertIn(f"Download: {download} GB", result.stdout)
                self.assertIn("engram/*Q8_0*", result.stdout)
                self.assertIn("--exclude", result.stdout)

    def test_external_engram_is_complete_without_bundled_second_shard(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            model = Path(tmp) / "models" / "Qwen4-35B-A3B-GGUF"
            main = model / "UD-IQ4_XS" / "Qwen4-35B-A3B-UD-IQ4_XS-00001-of-00002.gguf"
            engram = model / "engram" / "Qwen4-35B-A3B-engram-Q8_0.gguf_file"
            main.parent.mkdir(parents=True)
            engram.parent.mkdir(parents=True)
            main.touch()
            engram.touch()
            env = os.environ.copy()
            env["HOME"] = tmp
            result = subprocess.run(
                [
                    "bash", str(ROOT / "scripts" / "install.sh"),
                    "--dry-run", "--profile", "safe32", "--engram", "q8",
                    "--model-dir", str(Path(tmp) / "models"),
                    "--no-config", "--skip-llama",
                ],
                capture_output=True, text=True, check=False, env=env,
            )
            self.assertEqual(result.returncode, 0, result.stderr)
            self.assertIn("Model already present; skipping download", result.stdout)
            self.assertNotIn("hf download", result.stdout)

    @unittest.skipUnless(sys.platform.startswith("linux"), "AMD GTT check is Linux-only")
    def test_amd_uma_check_is_read_only(self) -> None:
        result = subprocess.run(
            ["bash", str(ROOT / "scripts" / "amd-uma.sh"), "--check"],
            capture_output=True,
            text=True,
            check=False,
        )
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn("ttm.pages_limit", result.stdout)

    def test_shifter_help(self) -> None:
        result = subprocess.run(
            ["bash", str(ROOT / "scripts" / "install-shifter.sh"), "--help"],
            capture_output=True,
            text=True,
            check=False,
        )
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn("--no-model", result.stdout)

    def test_runtime_help(self) -> None:
        result = subprocess.run(
            ["bash", str(ROOT / "scripts" / "runtime.sh"), "--help"],
            capture_output=True,
            text=True,
            check=False,
        )
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn("select auto|shifter|llamacpp", result.stdout)
        self.assertIn("--device", result.stdout)
        self.assertIn("rust-pi", result.stdout)

    def test_models_help(self) -> None:
        result = subprocess.run(
            ["bash", str(ROOT / "scripts" / "models.sh"), "--help"],
            capture_output=True,
            text=True,
            check=False,
        )
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn("never downloads", result.stdout)

    def test_runtime_defaults_to_reference_pi_and_rust_pi_alias(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            tmpdir = Path(tmp)
            bindir = tmpdir / "bin"
            datadir = tmpdir / "data"
            bindir.mkdir()
            datadir.mkdir()
            for name, label in (("pi", "REFERENCE"), ("rust-pi", "RUST"),
                                ("pi-rust", "PARITY")):
                script = bindir / name
                script.write_text(
                    f'#!/usr/bin/env bash\nprintf "{label}:%s\\n" "$*"\n',
                    encoding="utf-8",
                )
                script.chmod(0o755)
            for name in ("start-llm.sh", "start-shifter.sh"):
                script = datadir / name
                script.write_text("#!/usr/bin/env bash\nexit 0\n", encoding="utf-8")
                script.chmod(0o755)
            env = os.environ.copy()
            env["HOME"] = str(tmpdir)
            env["PATH"] = f"{bindir}:{env.get('PATH', '')}"
            base = [
                "bash", str(ROOT / "scripts" / "runtime.sh"),
                "--data-dir", str(datadir), "--no-config", "--quiet",
            ]
            subprocess.run(base + ["select", "llamacpp"], check=True, env=env,
                           capture_output=True, text=True)
            default = subprocess.run(
                base + ["--no-start", "run"], check=False, env=env,
                capture_output=True, text=True,
            )
            self.assertEqual(default.returncode, 0, default.stderr)
            self.assertIn("REFERENCE:--provider llamacpp --model qwen4-35b-a3b",
                          default.stdout)
            rust = subprocess.run(
                base + ["--no-start", "--agent", "rust-pi", "run"], check=False,
                env=env, capture_output=True, text=True,
            )
            self.assertEqual(rust.returncode, 0, rust.stderr)
            self.assertIn("RUST:--provider llamacpp --model qwen4-35b-a3b", rust.stdout)
            parity = subprocess.run(
                base + ["--no-start", "--agent", "pi-rust", "run"], check=False,
                env=env, capture_output=True, text=True,
            )
            self.assertEqual(parity.returncode, 0, parity.stderr)
            self.assertIn("PARITY:--provider llamacpp --model qwen4-35b-a3b",
                          parity.stdout)

    def test_pi_rust_agent_dir_sync(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            tmpdir = Path(tmp)
            shared = tmpdir / "shared"
            shared.mkdir()
            (shared / "settings.json").write_text(
                '{"packages": ["npm:@rochecompaan/pi-context-paging@0.3.12", '
                '"npm:some-other-extension"], "contextPaging": {"enabled": true}}',
                encoding="utf-8",
            )
            (shared / "models.json").write_text("{}", encoding="utf-8")
            (shared / "sessions").mkdir()
            datadir = tmpdir / "data"
            agent = datadir / "pi-rust-agent"
            env = os.environ.copy()
            env["PI_CODING_AGENT_SHARED"] = str(shared)
            env["PI_RUST_AGENT_DIR"] = str(agent)
            script = str(ROOT / "scripts" / "pi-rust-agent.sh")
            first = subprocess.run(["bash", script, "sync"], check=True,
                                   env=env, capture_output=True, text=True)
            self.assertIn("changed", first.stdout)
            settings = json.loads((agent / "settings.json").read_text(encoding="utf-8"))
            self.assertEqual(settings["packages"], [
                "npm:some-other-extension",
                "npm:@rochecompaan/pi-context-paging@0.4.0",
            ])
            self.assertTrue(settings["contextPaging"]["enabled"])
            # Shared state is linked, not copied, and the shared pin is untouched.
            self.assertTrue((agent / "models.json").is_symlink())
            self.assertTrue((agent / "sessions").is_symlink())
            self.assertTrue((agent / "npm").is_dir())
            shared_settings = json.loads((shared / "settings.json").read_text(encoding="utf-8"))
            self.assertIn("npm:@rochecompaan/pi-context-paging@0.3.12",
                          shared_settings["packages"])
            # A second sync is a no-op.
            second = subprocess.run(["bash", script, "sync"], check=True,
                                    env=env, capture_output=True, text=True)
            self.assertIn("unchanged", second.stdout)

    def test_runtime_switch_writes_env_without_downloading(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            tmpdir = Path(tmp)
            for name in ("start-llm.sh", "start-shifter.sh"):
                script = tmpdir / name
                script.write_text("#!/usr/bin/env bash\nexit 0\n", encoding="utf-8")
                script.chmod(0o755)
            env = os.environ.copy()
            env["HOME"] = str(tmpdir)
            env["FREE_PI_IGNORE_EGPU"] = "1"
            result = subprocess.run(
                ["bash", str(ROOT / "scripts" / "runtime.sh"), "--data-dir", str(tmpdir),
                 "--no-config", "select", "auto"],
                capture_output=True, text=True, check=False, env=env,
            )
            self.assertEqual(result.returncode, 0, result.stderr)
            self.assertEqual((tmpdir / "runtime").read_text(encoding="utf-8").strip(), "auto")
            runtime_env = (tmpdir / "runtime.env").read_text(encoding="utf-8")
            self.assertIn('FREE_PI_RUNTIME="shifter"', runtime_env)
            self.assertIn("export PORT=", runtime_env)
            result = subprocess.run(
                ["bash", str(ROOT / "scripts" / "runtime.sh"), "--data-dir", str(tmpdir),
                 "--no-config", "select", "llamacpp", "--device", "Vulkan0"],
                capture_output=True, text=True, check=False, env=env,
            )
            self.assertEqual(result.returncode, 0, result.stderr)
            self.assertIn('LLAMA_DEVICE="Vulkan0"',
                          (tmpdir / "runtime.env").read_text(encoding="utf-8"))
            result = subprocess.run(
                ["bash", str(ROOT / "scripts" / "runtime.sh"), "--data-dir", str(tmpdir),
                 "--no-config", "select", "llamacpp", "--device", "Vulkan0,Vulkan1",
                 "--tensor-split", "6,1"],
                capture_output=True, text=True, check=False, env=env,
            )
            self.assertEqual(result.returncode, 0, result.stderr)
            hybrid_env = (tmpdir / "runtime.env").read_text(encoding="utf-8")
            self.assertIn('LLAMA_DEVICE="Vulkan0,Vulkan1"', hybrid_env)
            self.assertIn('LLAMA_TENSOR_SPLIT="6,1"', hybrid_env)
            self.assertIn('LLAMA_SPLIT_MODE="layer"', hybrid_env)


if __name__ == "__main__":
    unittest.main()
