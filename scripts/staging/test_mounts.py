"""Run the cleanup logic on a disposable filesystem without mount privileges."""
import os
from pathlib import Path
import subprocess
import tempfile
import unittest


SCRIPTS = Path(__file__).resolve().parent


class StagingMounts(unittest.TestCase):
    def setUp(self):
        temporary = tempfile.TemporaryDirectory()
        self.addCleanup(temporary.cleanup)
        self.root = Path(temporary.name)
        self.stage = self.root / "run/r2p-staging"
        self.leaf = self.root / "sys/fs/cgroup/memory/r2p-judge0-staging"
        # Replace privileged operations only in the private test copy.
        host = (SCRIPTS / "host.sh").read_text().replace("/run/r2p-staging", str(self.stage))
        host = host.replace("/sys/fs/cgroup", str(self.root / "sys/fs/cgroup"))
        host = host.replace('"$EUID" == 0', '1 == 1')
        (self.root / "host.sh").write_text(host + """
check_host() { :; }
docker() { echo "${FAKE_CONTAINERS:-}"; }
stat() {
  case "$2" in
    %u) echo 0 ;;
    %a) if [[ -d "$3" ]]; then echo 755; else command stat "$@"; fi ;;
    %T) echo cgroupfs ;;
    *) command stat "$@" ;;
  esac
}
mountpoint() { [[ "$2" == "$stage/cgroups/memory" ]]; }
umount() { echo "$1" >> "$stage/../unmounted"; }
""")
        script = (SCRIPTS / "cleanup").read_text()
        script = script.replace('"$alias_path" -ef "$path"', '-f "$stage/../same-inode"')
        (self.root / "cleanup").write_text(script)
        for name in ("memory", "cpuacct", "cpuset"):
            controller = self.leaf.parent.parent / name
            controller.mkdir(parents=True)
            (controller / "tasks").touch()

    def cleanup(self, success=True, **settings):
        result = subprocess.run(["bash", "cleanup"], cwd=self.root, env=dict(os.environ, **settings),
                                capture_output=True, text=True)
        self.assertEqual(result.returncode == 0, success, result.stderr)
        return result.stderr

    def test_empty_and_partial_cleanup_repeat(self):
        (self.stage / "devices").mkdir(parents=True)
        (self.stage / "devices/null").touch()
        self.cleanup()
        self.cleanup()
        self.assertFalse(self.stage.exists())

    def test_running_containers_block_cleanup(self):
        self.assertIn("running containers", self.cleanup(False, FAKE_CONTAINERS="worker"))

    def test_busy_and_nested_groups_preserved(self):
        self.leaf.mkdir()
        tasks = self.leaf / "tasks"
        tasks.write_text("123\n")
        self.assertIn("Active", self.cleanup(False))
        tasks.write_text("")
        (self.leaf / "box-0").mkdir()
        self.assertIn("remaining sandbox", self.cleanup(False))

    def test_mismatched_alias_and_symlink_refused(self):
        alias = self.stage / "cgroups/memory"
        alias.mkdir(parents=True)
        self.assertIn("Unexpected controller alias", self.cleanup(False))
        alias.rmdir()
        alias.symlink_to(self.leaf.parent)
        self.assertIn("Unexpected staging directory", self.cleanup(False))
        self.assertFalse((self.stage.parent / "unmounted").exists())

    def test_matching_legacy_alias_detached_once(self):
        alias = self.stage / "cgroups/memory"
        alias.mkdir(parents=True)
        self.leaf.mkdir()
        (self.stage.parent / "same-inode").touch()
        # On v1, tasks is a kernel file and disappears with the cgroup.
        (self.leaf / "tasks").touch()
        with (self.root / "host.sh").open("a") as host:
            host.write('rmdir() { if [[ -f "$1/tasks" ]]; then unlink "$1/tasks"; fi; command rmdir "$1"; }\n')
        self.cleanup()
        self.cleanup()
        self.assertEqual((self.stage.parent / "unmounted").read_text().splitlines(), [str(alias)])

    def test_management_can_stop_with_inaccessible_legacy_aliases(self):
        scripts = self.root / "scripts/staging"
        scripts.mkdir(parents=True)
        (scripts / "manage").write_text((SCRIPTS / "manage").read_text())
        (scripts / "host.sh").write_text((self.root / "host.sh").read_text() + """
docker() { echo "$*" >> calls; }
""")
        private = self.root / "deploy/r2p/staging.env"
        private.parent.mkdir(parents=True)
        private.touch(mode=0o600)
        (self.stage / "cgroups").mkdir(mode=0o700, parents=True)
        for action in ("status", "stop", "start"):
            result = subprocess.run(["bash", "scripts/staging/manage", action], cwd=self.root,
                                    capture_output=True, text=True)
            if action == "start":
                self.assertNotEqual(result.returncode, 0)
                self.assertIn("Legacy staging aliases", result.stderr)
            else:
                self.assertEqual(result.returncode, 0, result.stderr)
        calls = (self.root / "calls").read_text().splitlines()
        self.assertEqual([call.split()[-1] for call in calls], ["ps", "down"])
        self.assertTrue(all("--project-name r2p-judge0-staging" in call for call in calls))
