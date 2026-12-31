#!/usr/bin/env python3
"""Extensive regression, logic, and integrity tests for ImmortalBeggar's AntiGem plugins."""
import json
import os
import subprocess
import tempfile
import unittest

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))


def load_json(path):
    with open(path, "r", encoding="utf-8") as f:
        return json.load(f)


class TestPlugins(unittest.TestCase):
    def test_index_and_manifests_in_sync(self):
        index = load_json(os.path.join(ROOT, "antigem-plugins.json"))
        self.assertGreaterEqual(len(index["plugins"]), 3)
        for entry in index["plugins"]:
            pdir = os.path.join(ROOT, entry["path"])
            manifest = load_json(os.path.join(pdir, "manifest.json"))
            pjson = load_json(os.path.join(pdir, "plugin.json"))
            cjson = load_json(os.path.join(pdir, ".claude-plugin", "plugin.json"))
            self.assertEqual(entry["id"], manifest["id"])
            self.assertEqual(entry["version"], manifest["version"])
            self.assertEqual(entry["version"], pjson["version"])
            self.assertEqual(entry["version"], cjson["version"])
            self.assertIn(manifest.get("manifest_version"), (2, 3))
            self.assertTrue(os.path.isfile(os.path.join(pdir, manifest["icon"])))
            self.assertTrue(os.path.isfile(os.path.join(pdir, "skills", f"{entry['id']}.md")))
            self.assertTrue(os.path.isfile(os.path.join(pdir, "skills", entry["id"], "SKILL.md")))

    def test_bash_syntax_all_scripts(self):
        for dp, _, fn in os.walk(ROOT):
            for f in fn:
                if f.endswith(".sh"):
                    path = os.path.join(dp, f)
                    res = subprocess.run(["bash", "-n", path], capture_output=True, text=True)
                    self.assertEqual(res.returncode, 0, f"{path}: {res.stderr}")

    def test_shell_error_classification(self):
        shell_sh = os.path.join(ROOT, "google-cloud-offload/skills/google-cloud-offload/scripts/shell.sh")
        with open(shell_sh, "r", encoding="utf-8") as f:
            src = f.read()
        snippet = "classify_gsh_error() {" + src.split("classify_gsh_error() {")[1].split("# --- gcloud wrapper")[0]
        cases = [
            ("Weekly usage limit reached", 12, "OFFLOAD_ERR=QUOTA_EXCEEDED"),
            ("ENOSPC: No space left on device", 13, "OFFLOAD_ERR=DISK_FULL"),
            ("Please accept updated Terms of Service", 11, "OFFLOAD_ERR=AUTH_OR_POLICY"),
            ("ERROR: Tunnel stopped unexpectedly", 10, "OFFLOAD_ERR=NETWORK"),
        ]
        for msg, exp_rc, exp_tag in cases:
            with tempfile.NamedTemporaryFile("w", delete=False) as tf:
                tf.write(msg)
                p = tf.name
            try:
                res = subprocess.run(["bash", "-c", snippet + f'\nclassify_gsh_error "{p}"'], capture_output=True, text=True)
                self.assertEqual(res.returncode, exp_rc)
                self.assertIn(exp_tag, res.stderr)
            finally:
                os.unlink(p)

    def test_shell_compile_sdk_autodetect(self):
        with tempfile.TemporaryDirectory() as td:
            app_dir = os.path.join(td, "app")
            os.makedirs(app_dir)
            with open(os.path.join(app_dir, "build.gradle.kts"), "w", encoding="utf-8") as f:
                f.write("android {\n    compileSdk = 36\n}\n")
            cmd = (
                'ROOT="' + td + '"; DETECTED_SDK=""; '
                'for gf in "$ROOT/app/build.gradle.kts" "$ROOT/app/build.gradle"; do '
                '[ -f "$gf" ] && DETECTED_SDK="$(grep -E "compileSdk\\s*=?\\s*[0-9]+" "$gf" | head -1 | grep -oE "[0-9]+" | head -1 || true)" && [ -n "$DETECTED_SDK" ] && break; '
                'done; echo "$DETECTED_SDK"'
            )
            res = subprocess.run(["bash", "-c", cmd], capture_output=True, text=True)
            self.assertEqual(res.stdout.strip(), "36")

    def test_decide_all_task_modes(self):
        decide_sh = os.path.join(ROOT, "low-net-survival/skills/low-net-survival/scripts/decide.sh")
        for task, expected in [
            ("small-edit", "LOCAL_OFFLINE"),
            ("lint", "LOCAL_OFFLINE"),
            ("unit-test", "LOCAL_OFFLINE"),
            ("build-apk", "LOCAL_OFFLINE"),
            ("persistent-server", "CLOUD_VM"),
            ("ml-gpu", "COLAB"),
        ]:
            res = subprocess.run(["bash", decide_sh, "--json", "--skip-net", task, ROOT], capture_output=True, text=True)
            self.assertEqual(res.returncode, 0, res.stderr)
            data = json.loads(res.stdout)
            self.assertEqual(data["decision"], expected, f"task={task}: {data}")

    def test_net_check_offline_fallback(self):
        net_sh = os.path.join(ROOT, "low-net-survival/skills/low-net-survival/scripts/net-check.sh")
        # Unreachable port triggers OFFLINE + exit 10
        res = subprocess.run(["bash", net_sh, "--json", "http://127.0.0.1:9/nonexistent"], capture_output=True, text=True)
        self.assertEqual(res.returncode, 10)
        data = json.loads(res.stdout)
        self.assertEqual(data["net_mode"], "OFFLINE")

    def test_vm_always_free_zone_guard(self):
        vm_sh = os.path.join(ROOT, "google-cloud-offload/skills/google-cloud-offload/scripts/vm.sh")
        res = subprocess.run(["bash", vm_sh, "create", "test-vm", "europe-west1-b"], capture_output=True, text=True)
        # Exit 2 if gcloud missing on CI, exit 3 if gcloud exists and zone guard blocks
        self.assertIn(res.returncode, (2, 3))
        if res.returncode == 3:
            self.assertIn("Always Free", res.stderr)

    def test_colab_notebook_gpu(self):
        colab_sh = os.path.join(ROOT, "google-cloud-offload/skills/google-cloud-offload/scripts/colab.sh")
        with tempfile.TemporaryDirectory() as td:
            py = os.path.join(td, "train.py")
            nb = os.path.join(td, "train.ipynb")
            with open(py, "w", encoding="utf-8") as f:
                f.write("print('ok')\n")
            res = subprocess.run(["bash", colab_sh, "new-notebook", py, nb, "--gpu"], capture_output=True, text=True)
            self.assertEqual(res.returncode, 0, res.stderr)
            d = load_json(nb)
            self.assertEqual(d["metadata"].get("accelerator"), "GPU")
            self.assertEqual(len(d["cells"]), 1)

    def test_wizard_check_json_and_help(self):
        wiz = os.path.join(ROOT, "google-cloud-offload/skills/google-cloud-offload/scripts/wizard.sh")
        res = subprocess.run(["bash", wiz, "--check", "--json"], capture_output=True, text=True)
        self.assertEqual(res.returncode, 0, res.stderr)
        d = json.loads(res.stdout)
        self.assertIn("tools", d)
        self.assertIn("gdrive_authorized", d)
        help_res = subprocess.run(["bash", wiz, "--help"], capture_output=True, text=True)
        self.assertEqual(help_res.returncode, 0)
        self.assertIn("--auth-drive", help_res.stdout)
        bad_res = subprocess.run(["bash", wiz, "--unknown-flag"], capture_output=True, text=True)
        self.assertEqual(bad_res.returncode, 2)
        bad_prof = subprocess.run(["bash", wiz, "--profile", "invalid_prof"], capture_output=True, text=True)
        self.assertEqual(bad_prof.returncode, 2)

    def test_toolkit_search_and_check_deps(self):
        tk = os.path.join(ROOT, "termux-research-toolkit/skills/termux-research-toolkit/scripts/toolkit.sh")
        res = subprocess.run(["bash", tk, "check-deps"], capture_output=True, text=True)
        self.assertEqual(res.returncode, 0)
        self.assertIn("curl", res.stdout)
        s_res = subprocess.run(["bash", tk, "search", "Always Free", os.path.join(ROOT, "README.md")], capture_output=True, text=True)
        self.assertEqual(s_res.returncode, 0)
        self.assertIn("Always Free", s_res.stdout)

    def test_toolkit_find_pull_rejects_quotes(self):
        tk = os.path.join(ROOT, "termux-research-toolkit/skills/termux-research-toolkit/scripts/toolkit.sh")
        res = subprocess.run(["bash", tk, "find-pull", "foo';rm -rf"], capture_output=True, text=True)
        self.assertEqual(res.returncode, 2)
        self.assertIn("invalid characters", res.stderr)

    def test_drive_missing_remote_fails_cleanly(self):
        drv = os.path.join(ROOT, "google-cloud-offload/skills/google-cloud-offload/scripts/drive.sh")
        env = os.environ.copy()
        env["GDRIVE_REMOTE"] = "nonexistent_remote_xyz"
        res = subprocess.run(["bash", drv, "status", "--json"], env=env, capture_output=True, text=True)
        self.assertEqual(res.returncode, 2)

    def test_delegate_yolo_safety_guard(self):
        dlg = os.path.join(ROOT, "low-net-survival/skills/low-net-survival/scripts/delegate.sh")
        res = subprocess.run(["bash", dlg, "run", "--yolo", "job1", "echo hi"], capture_output=True, text=True)
        self.assertEqual(res.returncode, 3)
        self.assertIn("ALLOW_YOLO=1", res.stderr)
        h_res = subprocess.run(["bash", dlg, "--help"], capture_output=True, text=True)
        self.assertEqual(h_res.returncode, 0)
        self.assertIn("doctor", h_res.stdout)

    def test_bundle_pack_and_apply(self):
        bnd = os.path.join(ROOT, "low-net-survival/skills/low-net-survival/scripts/bundle.sh")
        with tempfile.TemporaryDirectory() as td:
            src = os.path.join(td, "src")
            dst = os.path.join(td, "dst")
            os.makedirs(src)
            subprocess.run(["git", "init", src], check=True, capture_output=True)
            subprocess.run(["git", "-C", src, "config", "user.email", "t@example.com"], check=True)
            subprocess.run(["git", "-C", src, "config", "user.name", "t"], check=True)
            with open(os.path.join(src, "a.txt"), "w", encoding="utf-8") as f:
                f.write("v1\n")
            subprocess.run(["git", "-C", src, "add", "."], check=True)
            subprocess.run(["git", "-C", src, "commit", "-m", "init"], check=True, capture_output=True)
            subprocess.run(["git", "clone", src, dst], check=True, capture_output=True)
            with open(os.path.join(src, "a.txt"), "w", encoding="utf-8") as f:
                f.write("v2\n")
            patch_gz = os.path.join(td, "diff.patch.gz")
            p_res = subprocess.run(["bash", bnd, "pack", src, patch_gz], capture_output=True, text=True)
            self.assertEqual(p_res.returncode, 0, p_res.stderr)
            self.assertTrue(os.path.isfile(patch_gz))
            a_res = subprocess.run(["bash", bnd, "apply", patch_gz, dst], capture_output=True, text=True)
            self.assertEqual(a_res.returncode, 0, a_res.stderr)
            with open(os.path.join(dst, "a.txt"), "r", encoding="utf-8") as f:
                self.assertEqual(f.read(), "v2\n")

    def test_shell_quota_estimator_and_reset(self):
        import time
        shell_sh = os.path.join(ROOT, "google-cloud-offload/skills/google-cloud-offload/scripts/shell.sh")
        with tempfile.TemporaryDirectory() as td:
            env = os.environ.copy()
            env["XDG_CONFIG_HOME"] = td
            env.pop("GSHELL_ACCOUNT", None)
            env.pop("GSHELL_ACCOUNTS", None)
            # Works cleanly offline without usage.jsonl or gcloud configured
            empty_res = subprocess.run(["bash", shell_sh, "--project", ROOT, "quota", "--json"], env=env, capture_output=True, text=True)
            self.assertEqual(empty_res.returncode, 0, empty_res.stderr)
            empty_data = json.loads(empty_res.stdout)
            self.assertEqual(empty_data["total_hours_7d"], 0.0)

            log_dir = os.path.join(td, "google-cloud-offload")
            os.makedirs(log_dir, exist_ok=True)
            log_p = os.path.join(log_dir, "usage.jsonl")
            now = int(time.time())
            entries = [
                {"ts": now - 3600, "account": "a@example.com", "dur_s": 151200, "rc": 0},
                {"ts": now - 10 * 86400, "account": "b@example.com", "dur_s": 99999, "rc": 0},
                {"ts": now - 1200, "account": "b@example.com", "dur_s": 3600, "rc": 12, "quota_hit": True},
            ]
            with open(log_p, "w", encoding="utf-8") as f:
                for e in entries:
                    f.write(json.dumps(e) + "\n")

            res = subprocess.run(["bash", shell_sh, "--project", ROOT, "quota", "--json"], env=env, capture_output=True, text=True)
            self.assertEqual(res.returncode, 0, res.stderr)
            data = json.loads(res.stdout)
            by_acc = {r["account"]: r for r in data["accounts"]}
            self.assertEqual(by_acc["a@example.com"]["hours_7d"], 42.0)
            self.assertEqual(by_acc["a@example.com"]["status"], "APPROACHING_50H_CAP")
            self.assertEqual(by_acc["b@example.com"]["hours_7d"], 1.0)
            self.assertTrue(by_acc["b@example.com"]["quota_hit_24h"])
            self.assertEqual(by_acc["b@example.com"]["status"], "QUOTA_HIT_24H")

            rst1 = subprocess.run(["bash", shell_sh, "--project", ROOT, "quota-reset", "b@example.com"], env=env, capture_output=True, text=True)
            self.assertEqual(rst1.returncode, 0, rst1.stderr)
            res2 = subprocess.run(["bash", shell_sh, "--project", ROOT, "quota", "--json"], env=env, capture_output=True, text=True)
            by_acc2 = {r["account"]: r for r in json.loads(res2.stdout)["accounts"]}
            self.assertIn("a@example.com", by_acc2)
            self.assertNotIn("b@example.com", by_acc2)

            rst2 = subprocess.run(["bash", shell_sh, "--project", ROOT, "quota-reset"], env=env, capture_output=True, text=True)
            self.assertEqual(rst2.returncode, 0, rst2.stderr)
            self.assertFalse(os.path.exists(log_p))

    def test_shell_multi_account_rotation_and_skip(self):
        shell_sh = os.path.join(ROOT, "google-cloud-offload/skills/google-cloud-offload/scripts/shell.sh")
        with tempfile.TemporaryDirectory() as td:
            mock_gcloud = os.path.join(td, "gcloud")
            calls_log = os.path.join(td, "calls.log")
            with open(mock_gcloud, "w", encoding="utf-8") as f:
                f.write(
                    "#!/usr/bin/env bash\n"
                    "if [ \"$1\" = \"config\" ]; then exit 0; fi\n"
                    f"echo \"$*\" >> '{calls_log}'\n"
                    "case \"$*\" in\n"
                    "  *\"--account=a@example.com\"*) echo 'Weekly usage limit reached' >&2; exit 1 ;;\n"
                    "  *\"--account=b@example.com\"*) echo 'REMOTE_OK'; exit 0 ;;\n"
                    "esac\n"
                    "exit 1\n"
                )
            os.chmod(mock_gcloud, 0o755)
            env = os.environ.copy()
            env["XDG_CONFIG_HOME"] = td
            env["GCLOUD_BIN"] = mock_gcloud
            env["GSHELL_ACCOUNTS"] = "a@example.com,b@example.com"
            env.pop("GSHELL_ACCOUNT", None)

            # First run: hits quota (exit 12) on a@example.com, rotates automatically to b@example.com
            res1 = subprocess.run(["bash", shell_sh, "--project", ROOT, "probe"], env=env, capture_output=True, text=True)
            self.assertEqual(res1.returncode, 0, res1.stderr)
            self.assertIn("rotating to b@example.com", res1.stderr)
            self.assertIn("REMOTE_OK", res1.stdout)

            # Second run: a@example.com is marked <24h in usage.jsonl and skipped upfront
            open(calls_log, "w", encoding="utf-8").close()
            res2 = subprocess.run(["bash", shell_sh, "--project", ROOT, "probe"], env=env, capture_output=True, text=True)
            self.assertEqual(res2.returncode, 0, res2.stderr)
            self.assertIn("skipping quota-limited", res2.stderr)
            with open(calls_log, "r", encoding="utf-8") as cf:
                calls = cf.read()
            self.assertNotIn("a@example.com", calls)
            self.assertIn("b@example.com", calls)

    def test_unset_project_clear_errors(self):
        vm_sh = os.path.join(ROOT, "google-cloud-offload/skills/google-cloud-offload/scripts/vm.sh")
        dlg_sh = os.path.join(ROOT, "low-net-survival/skills/low-net-survival/scripts/delegate.sh")
        with tempfile.TemporaryDirectory() as td:
            mock_gcloud = os.path.join(td, "gcloud")
            with open(mock_gcloud, "w", encoding="utf-8") as f:
                f.write("#!/usr/bin/env bash\nexit 0\n")
            os.chmod(mock_gcloud, 0o755)
            env = os.environ.copy()
            env["GCLOUD_BIN"] = mock_gcloud
            env["PATH"] = f"{td}:{env.get('PATH', '')}"
            env.pop("CLOUDSDK_CORE_PROJECT", None)

            vm_res = subprocess.run(["bash", vm_sh, "status"], env=env, capture_output=True, text=True)
            self.assertEqual(vm_res.returncode, 2)
            self.assertIn("OFFLOAD_ERR=NO_GCP_PROJECT", vm_res.stderr)

            dlg_res = subprocess.run(["bash", dlg_sh, "doctor"], env=env, capture_output=True, text=True)
            self.assertEqual(dlg_res.returncode, 2)
            self.assertIn("--target=shell", dlg_res.stderr)

    def test_no_leaked_secrets(self):
        bad = ("GOCSPX" + "-", "apps.google" + "usercontent.com", "ya29" + ".", "@gmail" + ".com")
        for dp, dn, fn in os.walk(ROOT):
            dn[:] = [d for d in dn if d != ".git"]
            for f in fn:
                p = os.path.join(dp, f)
                if f.endswith((".jpg", ".png")):
                    continue
                with open(p, "r", errors="ignore", encoding="utf-8") as fh:
                    txt = fh.read()
                for b in bad:
                    self.assertNotIn(b, txt, f"Found {b} in {p}")


if __name__ == "__main__":
    unittest.main(verbosity=2)
