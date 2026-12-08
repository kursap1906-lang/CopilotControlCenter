import importlib.util
from pathlib import Path
import subprocess
import tempfile
import unittest
from unittest.mock import patch

spec = importlib.util.spec_from_file_location("sync", Path(__file__).with_name("branch-sync.py"))
sync = importlib.util.module_from_spec(spec)
spec.loader.exec_module(sync)


class BranchSyncTests(unittest.TestCase):
    def test_only_exact_clean_deployment_can_be_promoted(self):
        commit = "a" * 40
        sync.require_marker({"commit": commit, "includesLocalChanges": False}, commit)
        for marker in ({}, {"commit": "b" * 40, "includesLocalChanges": False},
                       {"commit": commit, "includesLocalChanges": True}):
            with self.assertRaises(RuntimeError):
                sync.require_marker(marker, commit)

    def test_wrong_branch_or_dirty_checkout_is_never_overwritten(self):
        for values in (["main"], ["staging", " M src/app.ts"]):
            with patch.object(sync, "git", side_effect=values), \
                    self.assertRaises(RuntimeError):
                sync.require_clean(Path("/fixture"), "staging")

    def test_fast_forward_rejects_diverged_history(self):
        with patch.object(sync, "require_clean"), \
                patch.object(sync, "git", side_effect=subprocess.CalledProcessError(1, ["git"])) as git:
            with self.assertRaises(subprocess.CalledProcessError):
                sync.fast_forward(Path("/fixture"), "staging", "release/staging")
            self.assertEqual(git.call_count, 1)

    def test_stale_approval_does_not_push_main(self):
        commit = "a" * 40
        with tempfile.TemporaryDirectory() as directory:
            with patch.object(sync, "STATE", Path(directory) / "state.json"), \
                    patch.object(sync, "require_clean"), patch.object(sync, "fetch"), \
                    patch.object(sync, "approvals", return_value=[{"id": "approval", "sha": commit}]), \
                    patch.object(sync, "git", side_effect=["b" * 40, "c" * 40]) as git, \
                    patch.object(sync.subprocess, "run", return_value=subprocess.CompletedProcess([], 1)):
                with self.assertRaisesRegex(RuntimeError, "changed"):
                    sync.synchronize(None)
                self.assertEqual(git.call_count, 2)


if __name__ == "__main__":
    unittest.main()
