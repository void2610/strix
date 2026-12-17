#!/usr/bin/env python3
"""Process exactly one owner-authorized, validated, pinned main deployment."""
import argparse
import datetime as dt
import fcntl
import json
import os
from pathlib import Path
import re
import subprocess as sp
import tempfile

REPO = "void2610/strix"
REPO_ID = 1203370653
OWNER_ID = 52399972
WORKFLOW = "testflight-m5-intent.yml"
WORKFLOW_PATH = ".github/workflows/" + WORKFLOW
JOB = "Validate M5 TestFlight intent"


def api(path, *args):
    return json.loads(sp.check_output(["gh", "api", "--hostname", "github.com", f"repos/{REPO}/{path}", *args]))


def approved(run, sha, workflow_id, since):
    return (
        type(run.get("id")) is int
        and run.get("workflow_id") == workflow_id
        and run.get("path", "").split("@", 1)[0] == WORKFLOW_PATH
        and run.get("repository", {}).get("id") == REPO_ID
        and run.get("head_repository", {}).get("id") == REPO_ID
        and run.get("actor", {}).get("id") == OWNER_ID
        and run.get("triggering_actor", {}).get("id") == OWNER_ID
        and run.get("event") == "workflow_dispatch"
        and run.get("run_attempt") == 1
        and run.get("head_branch") == "main"
        and run.get("head_sha") == sha
        and run.get("status") == "completed"
        and run.get("conclusion") == "success"
        and dt.datetime.fromisoformat(run["created_at"].replace("Z", "+00:00")) >= since
    )


def confirmed_job(jobs, sha):
    matches = [j for j in jobs if j.get("name") == JOB]
    return len(matches) == 1 and all((
        matches[0].get("head_sha") == sha, matches[0].get("status") == "completed",
        matches[0].get("conclusion") == "success",
    ))


def status(sha, run_id, state, description):
    api(f"statuses/{sha}", "-X", "POST", "-f", f"state={state}",
        "-f", "context=testflight/m5-signing", "-f", f"description={description}",
        "-f", f"target_url=https://github.com/{REPO}/actions/runs/{run_id}")


def process(repo, pin, since, state, dry_run):
    branch = api("branches/main")
    if branch.get("protected") is not True or branch.get("commit", {}).get("sha") != pin:
        raise ValueError("Protected main does not match the locally approved SHA")
    workflow = api(f"actions/workflows/{WORKFLOW}")
    if workflow.get("path") != WORKFLOW_PATH or type(workflow.get("id")) is not int:
        raise ValueError("Unexpected intent workflow identity")
    workflow_id = workflow["id"]
    recent = api(f"actions/workflows/{workflow_id}/runs?event=workflow_dispatch&status=success&per_page=25")
    for item in reversed(recent["workflow_runs"]):
        run_id = item["id"]
        if type(run_id) is not int or (state / f"{run_id}.started").exists():
            continue
        run = api(f"actions/runs/{run_id}")
        if run.get("id") != run_id or not approved(run, pin, workflow_id, since):
            continue
        if not confirmed_job(api(f"actions/runs/{run_id}/attempts/1/jobs")["jobs"], pin):
            continue
        if dry_run:
            print(f"Verified run {run_id}; no signing or GitHub status changes.")
            return
        if api("branches/main").get("commit", {}).get("sha") != pin:
            raise ValueError("main changed before execution")
        # Claim before any side effect. A crash or uncertain result is intentionally never retried.
        with (state / f"{run_id}.started").open("x") as marker:
            marker.write(f"{pin}\n")
            marker.flush()
            os.fsync(marker.fileno())
        status(pin, run_id, "pending", "Trusted M5 is signing")
        try:
            source = f"https://github.com/{REPO}.git"
            with tempfile.TemporaryDirectory(prefix="strix-m5-", dir=state) as scratch:
                checkout = Path(scratch) / "src"
                sp.run(["git", "init", "--quiet", str(checkout)], check=True)
                sp.run(["git", "-C", str(checkout), "-c", "core.hooksPath=/dev/null",
                        "fetch", "--quiet", "--depth=1", source, pin], check=True)
                actual = sp.check_output(["git", "-C", str(checkout), "rev-parse", "FETCH_HEAD"], text=True).strip()
                if actual != pin:
                    raise ValueError("Fetched source differs from local approval")
                sp.run(["git", "-C", str(checkout), "-c", "core.hooksPath=/dev/null",
                        "checkout", "--quiet", "--detach", pin], check=True)
                env = {k: os.environ[k] for k in ("HOME", "USER", "LOGNAME", "PATH", "XDG_STATE_HOME", "TESTFLIGHT_BUILD_FLOOR") if k in os.environ}
                env.update(RUNNER_TEMP=scratch, APPLE_TEAM_ID="8MDSKG4HM9")
                with (state / f"{run_id}.log").open("x") as log:
                    sp.run(["/bin/bash", "scripts/testflight.sh", "upload-local"],
                           cwd=checkout, env=env, stdout=log, stderr=sp.STDOUT, check=True)
        except Exception:
            status(pin, run_id, "failure", "M5 stopped; inspect local log before retry")
            raise
        status(pin, run_id, "success", "Apple accepted upload; processing not checked")
        return


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("--approved-sha", required=True)
    parser.add_argument("--not-before", required=True, help="UTC ISO timestamp; rejects pre-enrollment runs")
    parser.add_argument("--repo-dir", type=Path, required=True)
    parser.add_argument("--dry-run", action="store_true")
    args = parser.parse_args()
    if not re.fullmatch(r"[0-9a-f]{40}", args.approved_sha):
        parser.error("a full commit SHA is required")
    since = dt.datetime.fromisoformat(args.not_before.replace("Z", "+00:00"))
    if since.utcoffset() is None:
        parser.error("not-before must include a timezone")
    os.umask(0o077)
    state = Path.home() / "Library/Application Support/Strix/TestFlightBridge"
    state.mkdir(mode=0o700, parents=True, exist_ok=True)
    # Never run scripts from a working tree; repo-dir is the local approval anchor.
    if sp.check_output(["git", "-C", str(args.repo_dir), "rev-parse", f"{args.approved_sha}^{{commit}}"], text=True).strip() != args.approved_sha:
        parser.error("approved commit must exist locally")
    with (state / "poll.lock").open("a") as lock:
        fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
        process(args.repo_dir, args.approved_sha, since, state, args.dry_run)
