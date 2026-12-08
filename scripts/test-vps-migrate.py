#!/usr/bin/env python3
"""Unprivileged tests: never run apt, systemctl, Docker or a real restore."""
import hashlib
import io
import pathlib
import subprocess
import tarfile
import tempfile
import unittest

SCRIPT = pathlib.Path(__file__).with_name("vps-migrate.sh").resolve()


class MigrationTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        self.directory = pathlib.Path(self.temp.name)

    def shell(self, command, *args):
        return subprocess.run(
            ["bash", "-c", 'source "$1"; shift; ' + command, "test", str(SCRIPT), *map(str, args)],
            text=True, capture_output=True, check=False,
        )

    def archive(self, entries):
        path = self.directory / "rootfs.tar.gz"
        with tarfile.open(path, "w:gz") as archive:
            for name, kind, value in entries:
                member = tarfile.TarInfo(name)
                if kind == "symlink":
                    member.type = tarfile.SYMTYPE
                    member.linkname = value
                    archive.addfile(member)
                elif kind == "device":
                    member.type = tarfile.CHRTYPE
                    archive.addfile(member)
                elif kind == "block":
                    member.type = tarfile.BLKTYPE
                    archive.addfile(member)
                else:
                    data = value.encode()
                    member.size = len(data)
                    archive.addfile(member, io.BytesIO(data))
        return path

    def bundle(self):
        path = self.directory / "bundle"
        path.mkdir()
        files = """version ubuntu architecture restore-bytes source-hostname source-machine-id
packages.tsv users groups docker-version docker-driver running-containers containers.tsv
source-active-timers source-stopped-units vps-migrate.sh rootfs.tar.gz""".split()
        archive = self.archive([("./home/ubuntu/copilot-control-center/package.json", "file", "{}")])
        for name in files:
            (path / name).write_bytes(archive.read_bytes() if name == "rootfs.tar.gz" else b"2\n")
        (path / "SHA256SUMS").write_text("".join(
            f"{hashlib.sha256((path / name).read_bytes()).hexdigest()}  {name}\n" for name in files
        ))
        return path

    def test_syntax_and_help(self):
        subprocess.run(["bash", "-n", str(SCRIPT)], check=True)
        result = subprocess.run(["bash", str(SCRIPT), "--help"], capture_output=True, text=True)
        self.assertEqual(result.returncode, 0)
        self.assertIn("ARCHIVE-FIRST", result.stdout)

    def test_legacy_stream_is_disabled(self):
        result = subprocess.run(["bash", str(SCRIPT), "migrate-stream", "ubuntu@example.com"],
                                capture_output=True, text=True)
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("disabled", result.stderr)

    def test_path_and_ssh_validation(self):
        self.assertEqual(self.shell('validate_path "$1"; validate_host "$2"',
                                    "/mnt/large-disk/backup", "ubuntu@51.38.69.161").returncode, 0)
        for path in ("/", "/tmp/../etc", "/tmp/a;id", "/tmp/backup x"):
            self.assertNotEqual(self.shell('validate_path "$1"', path).returncode, 0)
        for host in ("-oProxyCommand=bad", "user@host;bad", "user@$(id)"):
            self.assertNotEqual(self.shell('validate_host "$1"', host).returncode, 0)

    def test_domain_validation(self):
        self.assertEqual(self.shell('validate_domain "$1"', "staging.copilotcontrolcenter.com").returncode, 0)
        for domain in ("--resolve", "https://example.com", "x;bad", "host"):
            self.assertNotEqual(self.shell('validate_domain "$1"', domain).returncode, 0)

    def test_valid_bundle(self):
        result = self.shell('verify_bundle "$1"', self.bundle())
        self.assertEqual(result.returncode, 0, result.stderr)

    def test_tampered_bundle(self):
        bundle = self.bundle()
        (bundle / "packages.tsv").write_text("modified")
        result = self.shell('verify_bundle "$1"', bundle)
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("Checksum mismatch", result.stderr)

    def test_missing_checksum_entry(self):
        bundle = self.bundle()
        manifest = bundle / "SHA256SUMS"
        manifest.write_text("\n".join(manifest.read_text().splitlines()[:-1]) + "\n")
        result = self.shell('verify_bundle "$1"', bundle)
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("Incomplete", result.stderr)

    def test_checksum_manifest_cannot_read_arbitrary_files(self):
        bundle = self.bundle()
        with (bundle / "SHA256SUMS").open("a") as stream:
            stream.write("0" * 64 + "  ../../etc/shadow\n")
        self.assertNotEqual(self.shell('verify_bundle "$1"', bundle).returncode, 0)

    def test_restore_member_validation(self):
        archive = self.archive([
            ("./home/ubuntu/copilot-control-center/package.json", "file", "{}"),
            ("./home/ubuntu/bin/tool", "file", "tool"),
            ("./home/ubuntu/bin/alias", "symlink", "tool"),
        ])
        result = self.shell('validate_restore_members "$1"', archive)
        self.assertEqual(result.returncode, 0, result.stderr)

    def test_path_traversal_is_rejected(self):
        archive = self.archive([("../../etc/shadow", "file", "bad")])
        self.assertNotEqual(self.shell('validate_restore_members "$1"', archive).returncode, 0)

    def test_writes_below_archive_symlinks_are_rejected(self):
        archive = self.archive([
            ("./home/ubuntu/link", "symlink", "other"),
            ("./home/ubuntu/link/file", "file", "bad"),
            ("./home/ubuntu/copilot-control-center/package.json", "file", "{}"),
        ])
        result = self.shell('validate_restore_members "$1"', archive)
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("under symlink", result.stderr)

    def test_device_files_are_rejected(self):
        archive = self.archive([("./home/ubuntu/device", "device", "")])
        self.assertNotEqual(self.shell('validate_restore_members "$1"', archive).returncode, 0)

    def test_docker_host_block_marker_is_skipped(self):
        archive = self.archive([
            ("./home/ubuntu/copilot-control-center/package.json", "file", "{}"),
            ("./var/lib/docker/volumes/backingFsBlockDev", "block", ""),
        ])
        result = self.shell('validate_restore_members "$1"', archive)
        self.assertEqual(result.returncode, 0, result.stderr)

    def test_other_block_devices_are_rejected(self):
        archive = self.archive([("./var/lib/docker/other", "block", "")])
        self.assertNotEqual(self.shell('validate_restore_members "$1"', archive).returncode, 0)

    def test_overlay_whiteouts_are_preserved(self):
        archive = self.archive([
            ("./home/ubuntu/copilot-control-center/package.json", "file", "{}"),
            ("./var/lib/containerd/io.containerd.snapshotter.v1.overlayfs/snapshots/42/fs/deleted", "device", ""),
        ])
        result = self.shell('validate_restore_members "$1"', archive)
        self.assertEqual(result.returncode, 0, result.stderr)

    def test_missing_workspace_is_rejected(self):
        archive = self.archive([("./etc/os-release", "file", "OS")])
        result = self.shell('validate_restore_members "$1"', archive)
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("workspace", result.stderr)

    def test_containers_stop_before_socket_and_runtime(self):
        calls = self.directory / "calls"
        stopped = self.directory / "stopped"
        result = self.shell(r'''
          calls="$1"; stopped="$2"
          docker() {
            if [[ "$1" == stop ]]; then
              printf 'containers\n' >>"$calls"; touch "$stopped"
            elif [[ "$1" == ps && ! -f "$stopped" ]]; then printf '%064d\n' 1; fi
          }
          stop_recorded_unit() { printf '%s\n' "$1" >>"$calls"; }
          systemctl() { return 3; }
          ps() { printf 'bash\n'; }
          findmnt() { return 0; }
          stop_containers_and_runtime
        ''', calls, stopped)
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(calls.read_text().splitlines(),
                         ["containers", "docker.socket", "docker.service", "containerd.service"])

    def test_live_restore_process_blocks_archive(self):
        result = self.shell(r'''
          docker() { return 0; }
          stop_recorded_unit() { return 0; }
          systemctl() { return 3; }
          ps() { printf 'containerd-shim\n'; }
          stop_containers_and_runtime
        ''')
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("processes remain", result.stderr)

    def test_running_container_blocks_archive(self):
        result = self.shell(r'''
          docker() { if [[ "$1" == ps ]]; then printf 'container\n'; fi; }
          stop_containers_and_runtime
        ''')
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("still running", result.stderr)

    def test_restart_recovery_order(self):
        calls = self.directory / "calls"
        result = self.shell(r'''
          calls="$1"
          STOPPED_UNITS=(cron.timer docker.socket docker.service containerd.service)
          SOURCE_WAS_DOCKER=true
          RUNNING_CONTAINERS=(first second)
          systemctl() { printf '%s %s\n' "$1" "$2" >>"$calls"; }
          docker() { printf 'container %s\n' "$2" >>"$calls"; }
          restore_source
        ''', calls)
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(calls.read_text().splitlines(), [
            "start containerd.service", "start docker.service", "start docker.socket",
            "start cron.timer", "container first", "container second",
        ])

    def test_capacity_fails_before_shutdown(self):
        result = self.shell(r'''
          require_root() { :; }; read_os() { VERSION_ID=26.04; }
          require_tools() { :; }; check_native_services() { :; }; check_mounts() { :; }
          docker() { :; }; check_storage() { :; }
          root_bytes() { printf '40000000000\n'; }
          available_bytes() { printf '2800000000\n'; }
          stop_containers_and_runtime() { printf 'UNSAFE_STOP\n'; }
          pack "$1" --confirm-source-downtime
        ''', self.directory / "bundle")
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("no services stopped", result.stderr)
        self.assertNotIn("UNSAFE_STOP", result.stdout)

    def test_malformed_packages_fail_before_apt(self):
        (self.directory / "packages.tsv").write_text("bad;command\t1\n")
        result = self.shell(r'''
          apt-get() { printf 'UNSAFE_APT\n'; }
          install_packages "$1"
        ''', self.directory)
        self.assertNotEqual(result.returncode, 0)
        self.assertNotIn("UNSAFE_APT", result.stdout)


if __name__ == "__main__":
    unittest.main()
