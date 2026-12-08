#!/usr/bin/env python3
"""Synchronize committed staging/main releases without overwriting local work."""
import fcntl
import importlib.util
import json
import os
from pathlib import Path
import re
import subprocess
import sys
import urllib.request

BASE = Path("/srv/copilotcontrolcenter")
REPOSITORY = "git@github.com:kursap1906-lang/CopilotControlCenter.git"
APP = BASE / "app"
PRODUCTION = BASE / "production"
STATE = BASE / "operations/repository-sync.json"
KEY = Path("/root/.ssh/ccc_repository")
SSH = f"ssh -i {KEY} -o IdentitiesOnly=yes -o BatchMode=yes -o StrictHostKeyChecking=yes -o ConnectTimeout=15"


def run(args, cwd=APP, capture=False, input=None):
    return subprocess.run(
        list(map(str, args)), cwd=cwd, check=True, input=input,
        stdout=subprocess.PIPE if capture else None,
        env={**os.environ, "GIT_SSH_COMMAND": SSH, "GIT_TERMINAL_PROMPT": "0"},
    ).stdout


def git(*args, cwd=APP):
    return run(["git", *args], cwd=cwd, capture=True).decode().strip()


def sha(value):
    if not isinstance(value, str) or not re.fullmatch(r"[a-f0-9]{40}", value):
        raise RuntimeError("Invalid release commit.")
    return value


def require_clean(path, branch):
    if git("branch", "--show-current", cwd=path) != branch:
        raise RuntimeError(f"{path}: expected {branch} branch.")
    if git("status", "--porcelain", cwd=path):
        raise RuntimeError(f"{path}: local changes block synchronization; nothing overwritten.")


def marker(environment):
    host = "staging" if environment == "staging" else "app"
    with urllib.request.urlopen(
        f"https://{host}.copilotcontrolcenter.com/deployment.json", timeout=15
    ) as response:
        return json.load(response)


def require_marker(value, commit):
    if value.get("commit") != commit or value.get("includesLocalChanges") is not False:
        raise RuntimeError("The exact clean release commit is not deployed.")


def fast_forward(path, branch, ref):
    require_clean(path, branch)
    git("merge-base", "--is-ancestor", "HEAD", ref, cwd=path)
    git("merge", "--ff-only", ref, cwd=path)


def fetch(path):
    if git("remote", "get-url", "release", cwd=path) != REPOSITORY:
        raise RuntimeError("Unexpected release repository.")
    git("fetch", "--no-tags", "release",
        "refs/heads/staging:refs/remotes/release/staging",
        "refs/heads/main:refs/remotes/release/main", cwd=path)


def approvals(control):
    sql = """
SELECT json_build_object('id', a.id, 'sha', a.details->>'sha')::text
FROM "AuditEvent" a
JOIN "TeamExecution" e ON e.id = a."targetId"
JOIN "Team" t ON t.id = e."teamId"
JOIN "SourceWorkspace" s ON s."projectId" = t."projectId" AND s."adminUserId" = a."userId"
JOIN "User" u ON u.id = a."userId"
WHERE a.action = 'SOURCE_RELEASE_APPROVED' AND u.role = 'ADMIN' AND u."lockedAt" IS NULL
  AND a.details->>'repository' = 'kursap1906-lang/CopilotControlCenter'
ORDER BY a."createdAt", a.id;
"""
    result = []
    original = control.DB
    try:
        for environment in ("staging", "production"):
            control.DB = f"ccc-{environment}-database-1"
            for row in control.psql(sql).splitlines():
                event = json.loads(row)
                event["id"] = f"{environment}:{event['id']}"
                result.append(event)
    finally:
        control.DB = original
    return result


def synchronize(control):
    require_clean(APP, "staging")
    require_clean(PRODUCTION, "main")
    fetch(APP)
    state = json.loads(STATE.read_text()) if STATE.exists() else {"approvals": []}
    blocked = []
    for event in approvals(control):
        if event["id"] in state["approvals"]:
            continue
        commit = sha(event["sha"])
        main = sha(git("rev-parse", "release/main"))
        # A previously published approval remains idempotent after newer releases.
        completed = subprocess.run(
            ["git", "merge-base", "--is-ancestor", commit, main], cwd=APP,
            stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL,
        )
        if completed.returncode not in (0, 1):
            raise RuntimeError("Cannot verify approval ancestry.")
        if completed.returncode == 1:
            staging = sha(git("rev-parse", "release/staging"))
            if commit != staging:
                blocked.append(event["id"])
                print(f"Approval {event['id']} blocked: staging changed before publication; "
                      "new approval required.", file=sys.stderr, flush=True)
                continue
            require_marker(marker("staging"), commit)
            git("merge-base", "--is-ancestor", main, commit)
            git("push", "release", f"{commit}:refs/heads/main")
        state["approvals"].append(event["id"])
        control.atomic_json(STATE, state)
    fetch(APP)
    for environment, path, branch in (
        ("staging", APP, "staging"), ("production", PRODUCTION, "main")
    ):
        fetch(path)
        commit = sha(git("rev-parse", f"release/{branch}", cwd=path))
        fast_forward(path, branch, f"release/{branch}")
        deployed = state.get(environment)
        if deployed == commit:
            require_marker(marker(environment), commit)
            continue
        run(["python3", BASE / "tools/vps-control.py", "restart",
             "--environment", environment])
        require_marker(marker(environment), commit)
        state[environment] = commit
        control.atomic_json(STATE, state)
        print(f"Verified {environment}: {commit}", flush=True)
    if blocked:
        raise RuntimeError("Approved staging changed before publication; new approval required: "
                           + ", ".join(blocked))


def main():
    if os.geteuid() != 0:
        raise RuntimeError("Run as the deployment service user (root).")
    os.umask(0o077)
    with (BASE / "operations/repository-sync.lock").open("a") as lock:
        try:
            fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
        except BlockingIOError:
            print("Synchronization already running.", flush=True)
            return
        spec = importlib.util.spec_from_file_location("control", BASE / "tools/vps-control.py")
        control = importlib.util.module_from_spec(spec)
        spec.loader.exec_module(control)
        synchronize(control)


if __name__ == "__main__":
    main()
