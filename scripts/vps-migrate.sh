#!/usr/bin/env bash
set -Eeuo pipefail
umask 077

readonly MIGRATION_VERSION=2
readonly APP_ROOT=/home/ubuntu/copilot-control-center
readonly ADMIN_SCRIPT=/usr/local/sbin/ccc-vps-migrate
readonly EXCLUDES=(
  ./dev ./proc ./sys ./run ./tmp ./boot ./lost+found
  ./var/log ./var/cache ./var/tmp
  ./var/lib/docker/rootfs './var/lib/docker/overlay2/*/merged'
  ./root/.ssh './home/*/.ssh'
)
readonly RESTORE_ROOTS=(home root opt srv usr/local var/lib/docker var/lib/containerd etc/docker)
STOPPED_UNITS=()
RUNNING_CONTAINERS=()
SOURCE_WAS_DOCKER=false
KEEP_SOURCE_STOPPED=false

log() { printf '[ccc-migration-v2] %s\n' "$*" >&2; }
fail() { log "ERROR: $*"; exit 1; }

usage() {
  cat <<'EOF'
ARCHIVE-FIRST VPS MIGRATION v2. Replaces the unsafe live-root stream.

On the OLD VPS (root, during an agreed maintenance window):
  bash vps-migrate.sh plan /mnt/large-disk/ccc-backup
  bash vps-migrate.sh pack /mnt/large-disk/ccc-backup --confirm-source-downtime

On the NEW, FRESH VPS (root; SSH key and sudo access to source required):
  bash vps-migrate.sh fetch ubuntu@OLD_VPS /mnt/large-disk/ccc-backup /root/ccc-backup
  bash vps-migrate.sh restore /root/ccc-backup staging.copilotcontrolcenter.com --confirm-fresh-target

If migration is abandoned, recover the OLD VPS:
  bash vps-migrate.sh resume /mnt/large-disk/ccc-backup

Flow: whole-root filesystem archive -> SHA256 + gzip verification -> SSH transfer
-> staged extraction -> exact apt package installation -> application restore -> Docker
start -> database/API checks -> HTTPS verification against THIS host.

This is not a bootable disk clone. No live /usr/lib, /etc/passwd, network, SSH,
bootloader, firewall or OS package database is overwritten. Home/root directories,
developer tools in /usr/local, /opt, /srv, Docker and containerd data are restored.
Other system configuration remains in rootfs.tar.gz for administrator review.
Only the existing Docker-hosted Control Center deployment is auto-started.
Unknown native services or custom Docker storage require manual migration.

Requirements: identical Ubuntu release and architecture; source Ubuntu apt repos
only; source package versions still available; default Docker storage paths;
fresh target, no old incomplete clone; enough disk space on BOTH hosts.
Archive includes API keys/passwords/private files. Kept mode 0600; transfer only
over SSH. Store on encrypted media, do not publish it. Never paste passwords.
Successful pack leaves source Docker STOPPED to prevent divergent databases or
duplicate AI jobs. Failed pack attempts to restore its original services.
DNS changes must be performed separately; this script never changes DNS.
EOF
}

require_root() { [[ "$EUID" -eq 0 ]] || fail "Run as root/sudo."; }
read_os() {
  # shellcheck disable=SC1091
  . /etc/os-release
  [[ "${ID:-}" == ubuntu && -n "${VERSION_ID:-}" ]] || fail "Ubuntu is required."
}
require_tools() {
  local tool
  for tool in "$@"; do command -v "$tool" >/dev/null || fail "Missing tool: $tool"; done
}
validate_host() {
  [[ "$1" =~ ^[a-zA-Z0-9._-]+@[a-zA-Z0-9.-]+$ ]] || fail "Use user@hostname or user@IPv4."
}
validate_path() {
  [[ "$1" =~ ^/[a-zA-Z0-9_/-]+$ && "$1" != / && "$1" != */../* ]] \
    || fail "Use an absolute bundle directory without spaces, dots or shell metacharacters."
}
validate_domain() {
  [[ "$1" =~ ^[a-zA-Z0-9]([a-zA-Z0-9.-]*[a-zA-Z0-9])?$ && "$1" == *.* ]] \
    || fail "Invalid HTTPS hostname."
}
available_bytes() { df -B1 --output=avail "$1" | awk 'NR == 2 {print $1}'; }
root_bytes() { du -sx -B1 / | awk '{print $1}'; }
confirm() {
  local answer
  printf '%s\nType exactly %s: ' "$1" "$2" >&2
  IFS= read -r answer
  [[ "$answer" == "$2" ]] || fail "Cancelled."
}
check_native_services() {
  local unit
  for unit in postgresql.service mysql.service mariadb.service redis-server.service mongod.service; do
    if systemctl is-active --quiet "$unit"; then
      fail "Native database $unit is running. This automatic restore supports Docker databases only."
    fi
  done
  local custom
  custom="$(find /etc/systemd/system -maxdepth 1 -type f -name '*.service' -print -quit)"
  [[ -z "$custom" ]] || fail "Custom native service $custom requires a separate stop/restore plan."
}
check_mounts() {
  python3 - <<'PY'
import json, subprocess
mounts = json.loads(subprocess.check_output(
    ["findmnt", "--json", "--list", "--output", "TARGET,FSTYPE"], text=True))["filesystems"]
ignored = ("overlay", "tmpfs", "devtmpfs", "proc", "sysfs", "cgroup2", "nsfs",
           "squashfs", "devpts", "securityfs", "pstore", "bpf", "configfs",
           "mqueue", "hugetlbfs", "debugfs", "tracefs", "fusectl", "autofs")
for mount in mounts:
    path = mount["target"]
    if path == "/" or path.startswith(("/dev", "/proc", "/sys", "/run", "/tmp", "/boot", "/mnt", "/media")):
        continue
    if mount["fstype"] not in ignored:
        raise SystemExit(f"Extra data mount {path} requires a separate backup; root archive uses --one-file-system.")
PY
}
check_storage() {
  [[ "$(docker info --format '{{.DockerRootDir}}')" == /var/lib/docker ]] \
    || fail "Non-default Docker data-root is not supported."
  [[ -d /var/lib/containerd ]] || fail "Missing containerd data directory."
}

plan() {
  require_root; read_os
  require_tools docker tar gzip sha256sum python3 flock
  [[ $# -eq 1 ]] || fail "Usage: plan /absolute/bundle-directory"
  validate_path "$1"
  check_native_services
  check_mounts
  docker info >/dev/null
  check_storage
  local parent required free
  parent="$(dirname "$1")"
  [[ -d "$parent" ]] || fail "Parent directory $parent does not exist. Mount a large disk first."
  required="$(root_bytes)"
  free="$(available_bytes "$parent")"
  log "Ubuntu $VERSION_ID / $(dpkg --print-architecture); conservative archive capacity $required bytes; available $free bytes."
  (( free > required + 1073741824 )) \
    || fail "Insufficient SOURCE disk space. Attach a disk with at least $((required / 1073741824 + 2)) GiB free; no services stopped."
}

restore_source() {
  local failed=0 unit id
  local index
  for ((index=${#STOPPED_UNITS[@]}-1; index>=0; index--)); do
    unit="${STOPPED_UNITS[index]}"
    systemctl start "$unit" || { log "FAILED to restart $unit"; failed=1; }
  done
  if [[ "$SOURCE_WAS_DOCKER" == true ]]; then
    for id in "${RUNNING_CONTAINERS[@]}"; do
      docker start "$id" >/dev/null || { log "FAILED to restart source container $id"; failed=1; }
    done
  fi
  return "$failed"
}
pack_cleanup() {
  local result=$?
  trap - EXIT INT TERM
  if [[ "$KEEP_SOURCE_STOPPED" != true ]]; then
    restore_source || result=1
  fi
  exit "$result"
}
stop_recorded_unit() {
  local unit="$1"
  if systemctl is-active --quiet "$unit"; then
    STOPPED_UNITS+=("$unit")
    systemctl stop "$unit"
  fi
}
stop_containers_and_runtime() {
  local -a running=()
  mapfile -t running < <(docker ps -q --no-trunc)
  if ((${#running[@]})); then docker stop --time 120 "${running[@]}" >/dev/null; fi
  [[ -z "$(docker ps -q)" ]] || fail "Containers are still running."
  stop_recorded_unit docker.socket
  stop_recorded_unit docker.service
  stop_recorded_unit containerd.service
  local unit
  for unit in docker.socket docker.service containerd.service; do
    if systemctl is-active --quiet "$unit"; then fail "$unit reactivated; archive refused."; fi
  done
  if ps -eo comm= | grep -Eq '^(dockerd|containerd|containerd-shim.*)$'; then
    fail "Docker/containerd processes remain (possibly live-restore). Archive refused."
  fi
  if findmnt -rn -o TARGET | grep -Eq '^/var/lib/(docker|containerd)/'; then
    fail "Container rootfs mounts remain. Archive refused."
  fi
}

pack() {
  [[ $# -eq 2 && "$2" == --confirm-source-downtime ]] \
    || fail "Usage: pack /bundle/path --confirm-source-downtime"
  local bundle="$1"
  plan "$bundle"
  exec 9>/run/lock/ccc-vps-archive.lock
  flock -n 9 || fail "Another archive operation is active."
  [[ ! -e "$bundle" ]] || fail "Bundle already exists; choose a NEW directory."
  if ps -eo args= | grep -Eq '[/]usr/local/sbin/ccc-vps-migrate stream-export'; then
    fail "Old stream-export is running; abort it before creating an archive."
  fi
  install -d -m 700 "$bundle"
  printf '%s\n' "$MIGRATION_VERSION" >"$bundle/version"
  printf '%s\n' "$VERSION_ID" >"$bundle/ubuntu"
  dpkg --print-architecture >"$bundle/architecture"
  root_bytes >"$bundle/restore-bytes"
  hostname >"$bundle/source-hostname"
  cat /etc/machine-id >"$bundle/source-machine-id"
  dpkg-query -W -f='${binary:Package}\t${Version}\t${db:Status-Abbrev}\n' \
    | awk -F '\t' '$3 ~ /^ii/ {print $1 "\t" $2}' >"$bundle/packages.tsv"
  awk -F: '$3>=1000 && $3<65534 {print}' /etc/passwd >"$bundle/users"
  awk -F: '$3>=1000 && $3<65534 {print}' /etc/group >"$bundle/groups"
  docker version --format '{{.Server.Version}}' >"$bundle/docker-version"
  docker info --format '{{.Driver}}' >"$bundle/docker-driver"
  docker ps -q --no-trunc >"$bundle/running-containers"
  docker ps --format '{{.ID}}\t{{.Names}}\t{{.Image}}' >"$bundle/containers.tsv"
  cp -- "$0" "$bundle/vps-migrate.sh"
  local repos
  repos="$(find /etc/apt/sources.list.d -maxdepth 1 -type f ! -name ubuntu.sources -print -quit)"
  [[ -z "$repos" ]] || fail "Third-party apt repositories require a reviewed repository migration: $repos"
  local unit
  SOURCE_WAS_DOCKER=true
  mapfile -t RUNNING_CONTAINERS <"$bundle/running-containers"
  trap pack_cleanup EXIT
  trap 'exit 130' INT
  trap 'exit 143' TERM
  mapfile -t STOPPED_UNITS < <(
    systemctl list-units --type=timer --state=active --no-legend | awk '{print $1}'
  )
  printf '%s\n' "${STOPPED_UNITS[@]}" | sed '/^$/d' >"$bundle/source-active-timers"
  for unit in "${STOPPED_UNITS[@]}"; do systemctl stop "$unit"; done
  log "Stopping containers cleanly, then Docker socket, daemon and containerd."
  stop_containers_and_runtime
  printf '%s\n' "${STOPPED_UNITS[@]}" | sed '/^$/d' >"$bundle/source-stopped-units"
  sync
  local -a excludes=()
  local path
  for path in "${EXCLUDES[@]}"; do excludes+=(--exclude="$path"); done
  excludes+=(--exclude=".${bundle}" --exclude=".${bundle}/*")
  log "Creating $bundle/rootfs.tar.gz (private; may contain credentials)."
  tar --one-file-system --sparse --numeric-owner --acls --xattrs \
    "${excludes[@]}" -czpf "$bundle/rootfs.tar.gz.partial" -C / .
  gzip -t "$bundle/rootfs.tar.gz.partial"
  tar -tzf "$bundle/rootfs.tar.gz.partial" >/dev/null
  mv "$bundle/rootfs.tar.gz.partial" "$bundle/rootfs.tar.gz"
  (
    cd "$bundle"
    sha256sum version ubuntu architecture restore-bytes source-hostname source-machine-id \
      packages.tsv users groups docker-version docker-driver running-containers containers.tsv \
      source-active-timers source-stopped-units vps-migrate.sh rootfs.tar.gz >SHA256SUMS
  )
  chmod 600 "$bundle"/*
  KEEP_SOURCE_STOPPED=true
  log "ARCHIVE VERIFIED. Source containers remain STOPPED to prevent data divergence."
  log "Transfer entire bundle over SSH. Recovery: bash $0 resume $bundle"
}

verify_bundle() {
  local bundle="$1"
  [[ -d "$bundle" && ! -L "$bundle" ]] || fail "Missing bundle directory."
  python3 - "$bundle" <<'PY'
import hashlib, pathlib, re, sys
b = pathlib.Path(sys.argv[1])
expected = set("""version ubuntu architecture restore-bytes source-hostname source-machine-id
packages.tsv users groups docker-version docker-driver running-containers containers.tsv
source-active-timers source-stopped-units vps-migrate.sh rootfs.tar.gz""".split())
seen = set()
for line in (b / "SHA256SUMS").read_text().splitlines():
    m = re.fullmatch(r"([0-9a-f]{64})  ([a-zA-Z0-9_.-]+)", line)
    if not m or m[2] not in expected or m[2] in seen:
        raise SystemExit("Invalid checksum manifest")
    p = b / m[2]
    if p.is_symlink() or not p.is_file():
        raise SystemExit(f"Invalid bundle file {p.name}")
    h = hashlib.sha256()
    with p.open("rb") as f:
        for chunk in iter(lambda: f.read(1024 * 1024), b""):
            h.update(chunk)
    if h.hexdigest() != m[1]:
        raise SystemExit(f"Checksum mismatch: {p.name}")
    seen.add(m[2])
if seen != expected:
    raise SystemExit("Incomplete checksum manifest")
if (b / "version").read_text().strip() != "2":
    raise SystemExit("Not a v2 archive")
PY
  gzip -t "$bundle/rootfs.tar.gz"
}

fetch() {
  require_root
  require_tools ssh python3 gzip
  [[ $# -eq 3 ]] || fail "Usage: fetch user@host /remote/bundle /local/bundle"
  local source="$1" remote="$2" local_dir="$3" file
  validate_host "$source"; validate_path "$remote"; validate_path "$local_dir"
  [[ ! -e "$local_dir" ]] || fail "Local bundle path exists; choose a new directory."
  local ssh_user="${SUDO_USER:-root}"
  local -a ssh_command=(runuser -u "$ssh_user" -- ssh -T -o BatchMode=yes -o ConnectTimeout=15)
  local parent size free
  parent="$(dirname "$local_dir")"
  [[ -d "$parent" ]] || fail "Local parent directory does not exist."
  size="$("${ssh_command[@]}" "$source" "sudo -n /usr/bin/bash $ADMIN_SCRIPT bundle-size $remote")"
  [[ "$size" =~ ^[0-9]+$ ]] || fail "Invalid remote bundle size."
  free="$(available_bytes "$parent")"
  (( free > size + 1073741824 )) || fail "Not enough space to download bundle."
  install -d -m 700 "$local_dir"
  # The root-owned reader restricts filenames and paths instead of granting sudo cat.
  for file in SHA256SUMS version ubuntu architecture restore-bytes source-hostname source-machine-id \
    packages.tsv users groups docker-version docker-driver running-containers containers.tsv \
    source-active-timers source-stopped-units vps-migrate.sh rootfs.tar.gz; do
    log "Fetching $file over SSH."
    "${ssh_command[@]}" "$source" "sudo -n /usr/bin/bash $ADMIN_SCRIPT read-bundle $remote $file" \
      >"$local_dir/$file.partial"
    mv "$local_dir/$file.partial" "$local_dir/$file"
  done
  verify_bundle "$local_dir"
  log "TRANSFER VERIFIED. Bundle: $local_dir"
}
bundle_size() {
  require_root
  [[ $# -eq 1 ]] || fail "Usage: bundle-size /bundle/path"
  validate_path "$1"
  [[ -d "$1" && ! -L "$1" && "$(stat -c '%u' "$1")" == 0 \
    && -f "$1/SHA256SUMS" && ! -L "$1/SHA256SUMS" ]] || fail "Not a root-owned bundle."
  du -sb "$1" | awk '{print $1}'
}
read_bundle() {
  require_root
  [[ $# -eq 2 ]] || fail "Usage: read-bundle /bundle/path filename"
  validate_path "$1"
  case "$2" in
    SHA256SUMS|version|ubuntu|architecture|restore-bytes|source-hostname|source-machine-id|packages.tsv|users|groups|docker-version|docker-driver|running-containers|containers.tsv|source-active-timers|source-stopped-units|vps-migrate.sh|rootfs.tar.gz) ;;
    *) fail "Filename not allowed." ;;
  esac
  [[ -f "$1/$2" && ! -L "$1/$2" && "$(stat -c '%u' "$1")" == 0 \
    && "$(stat -c '%u' "$1/$2")" == 0 ]] || fail "Bundle must be root-owned regular files."
  cat -- "$1/$2"
}

validate_restore_members() {
  python3 - "$1" "${RESTORE_ROOTS[@]}" <<'PY'
import pathlib, posixpath, re, sys, tarfile
roots = sys.argv[2:]
links, selected, hardlinks = set(), set(), []
with tarfile.open(sys.argv[1], "r|gz") as archive:
    for member in archive:
        name = member.name.removeprefix("./")
        if name.startswith("/") or ".." in pathlib.PurePosixPath(name).parts:
            raise SystemExit(f"Unsafe archive path: {name}")
        if not any(name == r or name.startswith(r + "/") for r in roots):
            continue
        # Docker recreates this host-specific block device; never extract it.
        if name == "var/lib/docker/volumes/backingFsBlockDev" and member.isblk():
            continue
        if name in selected:
            raise SystemExit(f"Duplicate archive entry: {name}")
        overlay_whiteout = (
            member.ischr() and member.devmajor == 0 and member.devminor == 0
            and re.fullmatch(r"var/lib/containerd/io\.containerd\.snapshotter\.v1\.overlayfs/snapshots/[0-9]+/(fs|work)/.+", name)
        )
        if not (member.isfile() or member.isdir() or member.issym() or member.islnk() or overlay_whiteout):
            raise SystemExit(f"Special file in restore selection: {name}")
        if member.issym() or member.islnk():
            target = member.linkname
            if member.islnk():
                resolved = posixpath.normpath(target.removeprefix("./"))
                if target.startswith("/") or resolved.startswith("../") or not any(resolved == r or resolved.startswith(r + "/") for r in roots):
                    raise SystemExit(f"Hardlink escapes restore selection: {name} -> {target}")
                hardlinks.append((name, resolved))
            # Absolute symlinks used by SDKs are preserved, but never traversed.
            links.add(name)
        selected.add(name)
for name in selected:
    if any(str(p) in links for p in pathlib.PurePosixPath(name).parents):
        raise SystemExit(f"Archive entry under symlink/hardlink: {name}")
for name, target in hardlinks:
    if target not in selected or target in links:
        raise SystemExit(f"Hardlink target is not a selected regular file: {name}")
if not any(n.startswith("home/ubuntu/copilot-control-center/") for n in selected):
    raise SystemExit("Control Center workspace is missing from archive")
PY
}

restore_users() {
  python3 - "$1" <<'PY'
import grp, pathlib, pwd, re, subprocess, sys
b = pathlib.Path(sys.argv[1])
groups, users = [], []
for line in (b / "groups").read_text().splitlines():
    name, _, gid, members = line.split(":")
    if not re.fullmatch(r"[a-z_][a-z0-9_-]*\$?", name) or not 1000 <= int(gid) < 65534:
        raise SystemExit("Invalid source group")
    try:
        found = grp.getgrnam(name)
        if found.gr_gid != int(gid): raise SystemExit(f"Group ID conflict: {name}")
    except KeyError:
        try: grp.getgrgid(int(gid))
        except KeyError: groups.append((name, gid))
        else: raise SystemExit(f"Group ID already used: {gid}")
for line in (b / "users").read_text().splitlines():
    name, _, uid, gid, _, home, shell = line.split(":")
    if not re.fullmatch(r"[a-z_][a-z0-9_-]*\$?", name) or not 1000 <= int(uid) < 65534 or home != f"/home/{name}":
        raise SystemExit("Unsupported source user")
    try:
        found = pwd.getpwnam(name)
        if (found.pw_uid, found.pw_gid, found.pw_dir) != (int(uid), int(gid), home):
            raise SystemExit(f"User identity conflict: {name}")
    except KeyError:
        try: pwd.getpwuid(int(uid))
        except KeyError: users.append((name, uid, gid, home, shell))
        else: raise SystemExit(f"UID already used: {uid}")
for name, gid in groups:
    subprocess.run(["groupadd", "--gid", gid, name], check=True)
for name, uid, gid, home, shell in users:
    subprocess.run(["useradd", "--uid", uid, "--gid", gid, "--home-dir", home, "--shell", shell, "--no-create-home", name], check=True)
PY
}

install_packages() {
  local bundle="$1"
  local -a packages=()
  mapfile -t packages < <(awk -F '\t' '{print $1 "=" $2}' "$bundle/packages.tsv")
  ((${#packages[@]})) || fail "Empty package inventory."
  local package
  for package in "${packages[@]}"; do
    [[ "$package" =~ ^[a-z0-9][a-z0-9+.:_-]*=[a-zA-Z0-9.+:~_-]+$ ]] || fail "Invalid apt package entry."
  done
  export DEBIAN_FRONTEND=noninteractive
  apt-get update
  # Resolve ALL exact versions before applying anything; never substitute silently.
  apt-get --simulate --no-remove install "${packages[@]}" >"$bundle/apt-plan.log"
  [[ ! -e /usr/sbin/policy-rc.d ]] || fail "Existing policy-rc.d requires administrator review."
  printf '#!/bin/sh\nexit 101\n' >/usr/sbin/policy-rc.d
  chmod 755 /usr/sbin/policy-rc.d
  trap 'rm -f /usr/sbin/policy-rc.d' EXIT
  apt-get -y --no-remove install "${packages[@]}" >"$bundle/apt-install.log" 2>&1
  rm -f /usr/sbin/policy-rc.d
  trap - EXIT
  dpkg --audit >"$bundle/dpkg-audit.log"
  [[ ! -s "$bundle/dpkg-audit.log" ]] || fail "dpkg audit failed; inspect $bundle/dpkg-audit.log."
}

verify_application() {
  local bundle="$1" domain="$2"
  local attempt id state ready=false
  for attempt in $(seq 1 90); do
    ready=true
    while IFS= read -r id; do
      [[ -n "$id" ]] || continue
      state="$(docker inspect --format '{{.State.Running}} {{if .State.Health}}{{.State.Health.Status}}{{else}}none{{end}}' "$id")"
      [[ "$state" == 'true healthy' || "$state" == 'true none' ]] || ready=false
    done <"$bundle/running-containers"
    [[ "$ready" == true ]] && break
    sleep 2
  done
  [[ "$ready" == true ]] || fail "Containers did not become ready; inspect docker ps and docker logs."
  docker exec ccc-staging-api-1 node -e \
    "fetch('http://127.0.0.1:3000/health/ready').then(async r=>{const b=await r.json();if(!r.ok||b.status!=='ok'||b.database!=='connected')process.exit(1)}).catch(()=>process.exit(1))" \
    || fail "API/database readiness failed."
  local args=(--fail --silent --show-error --max-time 30 --retry 5 --retry-delay 4 --noproxy '*')
  curl "${args[@]}" --resolve "$domain:443:127.0.0.1" "https://$domain/health/ready" >"$bundle/local-health.json"
  curl "${args[@]}" --resolve "$domain:443:127.0.0.1" "https://$domain/" >"$bundle/local-home.html"
  python3 - "$bundle" <<'PY'
import json, pathlib, sys
b = pathlib.Path(sys.argv[1])
health = json.loads((b / "local-health.json").read_text())
if health.get("status") != "ok" or health.get("database") != "connected":
    raise SystemExit("Local HTTPS API is not ready")
if "flutter_bootstrap.js" not in (b / "local-home.html").read_text():
    raise SystemExit("Local HTTPS Flutter UI missing")
PY
  log "LOCAL HTTPS VERIFIED on this new host. This is NOT a DNS cutover."
  log "Change domain A/AAAA to the NEW VPS, then independently verify https://$domain/health/ready."
}

restore() {
  require_root; read_os
  [[ $# -eq 3 && "$3" == --confirm-fresh-target ]] \
    || fail "Usage: restore /bundle/path domain --confirm-fresh-target"
  local bundle="$1" domain="$2"
  validate_path "$bundle"; validate_domain "$domain"
  require_tools python3 tar gzip sha256sum curl flock apt-get
  exec 9>/run/lock/ccc-vps-archive.lock
  flock -n 9 || fail "Another migration operation is active."
  verify_bundle "$bundle"
  [[ "$(cat "$bundle/ubuntu")" == "$VERSION_ID" \
    && "$(cat "$bundle/architecture")" == "$(dpkg --print-architecture)" ]] \
    || fail "Source and target must use the SAME Ubuntu release/architecture."
  [[ "$(cat "$bundle/source-machine-id")" != "$(cat /etc/machine-id)" ]] \
    || fail "Refusing to restore onto SOURCE host."
  local bytes
  bytes="$(cat "$bundle/restore-bytes")"
  [[ "$bytes" =~ ^[0-9]+$ ]] || fail "Invalid restore size."
  (( $(available_bytes /) > 2 * bytes + 2147483648 )) \
    || fail "Insufficient target free disk space for staging, packages and restored files."
  [[ ! -e "$APP_ROOT" ]] || fail "Workspace already exists. Reinstall fresh target after a previous partial clone."
  [[ ! -e /var/lib/docker && ! -e /var/lib/containerd ]] \
    || fail "Docker data already exists on target. Refusing to overwrite; use a fresh target."
  check_native_services
  validate_restore_members "$bundle/rootfs.tar.gz"
  confirm "This installs exact source packages and restores application files/data onto this FRESH target." RESTORE_ARCHIVE
  local stage
  stage="$(mktemp -d /var/tmp/ccc-vps-restore.XXXXXXXX)"
  chmod 700 "$stage"
  log "Extracting selected data into private staging directory: $stage"
  local -a selection=()
  mapfile -t selection < <(tar -tzf "$bundle/rootfs.tar.gz" | grep -E '^\./(home|root|opt|srv|usr/local|var/lib/docker|var/lib/containerd|etc/docker)/?$')
  ((${#selection[@]})) || fail "Archive has no supported restore roots."
  tar --numeric-owner --same-owner --same-permissions --acls --xattrs \
    --exclude='./var/lib/docker/volumes/backingFsBlockDev' \
    -xzpf "$bundle/rootfs.tar.gz" -C "$stage" "${selection[@]}"
  restore_users "$bundle"
  install_packages "$bundle"
  require_tools docker
  # Packages are installed through apt; never overwrite the live OS or dpkg database.
  local unit
  for unit in docker.socket docker.service containerd.service; do
    if systemctl is-active --quiet "$unit"; then systemctl stop "$unit"; fi
  done
  if ps -eo comm= | grep -Eq '^(dockerd|containerd|containerd-shim.*)$'; then
    fail "Target Docker/containerd processes remain; cold restore refused."
  fi
  local path
  for path in /var/lib/docker /var/lib/containerd; do
    if [[ -e "$path" ]]; then mv "$path" "${path}.before-ccc-$(date -u '+%Y%m%dT%H%M%SZ')"; fi
  done
  for path in var/lib/docker var/lib/containerd; do
    [[ -d "$stage/$path" ]] || fail "Missing cold data: $path"
    mv "$stage/$path" "/$path"
  done
  require_tools rsync
  for path in home root opt srv usr/local etc/docker; do
    if [[ -d "$stage/$path" ]]; then
      [[ ! -L "/$path" ]] || fail "Target restore root is a symlink: /$path"
      install -d "/$path"
      rsync -aHAX --numeric-ids "$stage/$path/" "/$path/"
    fi
  done
  # Only this exact, freshly created staging directory is removed.
  rm -rf -- "$stage"
  systemctl daemon-reload
  systemctl enable --now containerd.service docker.service
  [[ "$(docker version --format '{{.Server.Version}}')" == "$(cat "$bundle/docker-version")" ]] \
    || fail "Docker engine version mismatch."
  [[ "$(docker info --format '{{.Driver}}')" == "$(cat "$bundle/docker-driver")" ]] \
    || fail "Docker storage driver mismatch; do not start containers."
  local id
  while IFS= read -r id; do
    [[ "$id" =~ ^[0-9a-f]{64}$ ]] || fail "Invalid container ID."
    docker start "$id" >/dev/null
  done <"$bundle/running-containers"
  verify_application "$bundle" "$domain"
}

resume() {
  require_root
  [[ $# -eq 1 ]] || fail "Usage: resume /source/bundle"
  verify_bundle "$1"
  [[ "$(cat "$1/source-machine-id")" == "$(cat /etc/machine-id)" ]] || fail "Not the SOURCE host."
  mapfile -t STOPPED_UNITS <"$1/source-stopped-units"
  mapfile -t RUNNING_CONTAINERS <"$1/running-containers"
  SOURCE_WAS_DOCKER=true
  restore_source
  log "Source services resumed. Do not simultaneously enable the copied AI workers on target."
}

main() {
  case "${1:---help}" in
    --help|-h|help) usage ;;
    plan|pack|fetch|restore|resume|read-bundle|bundle-size)
      local command="$1"; shift
      case "$command" in
        plan) plan "$@" ;; pack) pack "$@" ;; fetch) fetch "$@" ;;
        restore) restore "$@" ;; resume) resume "$@" ;; read-bundle) read_bundle "$@" ;;
        bundle-size) bundle_size "$@" ;;
      esac
      ;;
    migrate-stream|stream-export|stream-preflight|migrate-from|export|prepare-target)
      fail "Unsafe v1 streaming/root-overlay disabled. Use v2 plan -> pack -> fetch -> restore. See --help."
      ;;
    *) usage >&2; exit 2 ;;
  esac
}
if [[ "${BASH_SOURCE[0]}" == "$0" ]]; then main "$@"; fi
