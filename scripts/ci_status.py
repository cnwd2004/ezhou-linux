#!/usr/bin/env python3
"""Diagnose a stuck GitHub Actions run (e.g. parked at "Build ISO").

Usage:
  python scripts/ci_status.py                # list recent runs + which step each is on
  python scripts/ci_status.py --run <id>     # detail one run: step timeline + live log tail
  python scripts/ci_status.py --run <id> --log   # dump the live job log (if GitHub serves it)
  python scripts/ci_status.py --watch <id>   # poll until the run finishes, then report

Why this exists
---------------
The GitHub web UI only renders a step's log AFTER the step finishes, so a run
that parks on "Build ISO" shows an empty log pane and looks like a black box.
The REST API is more useful:
  * /actions/runs/<id>/jobs      -> per-step status + started_at/completed_at
  * /actions/jobs/<job_id>/logs  -> the log stream, sometimes while still running
With those two we can tell "slow" apart from "hung" and name the exact stage.
"""
import calendar
import json
import os
import sys
import time
import urllib.request
import urllib.error

API = "https://api.github.com"
REPO = "cnwd2004/ezhou-linux"

# Live-build is the expensive stage. Historical good runs: Build ISO took
# 20-29 minutes on this repo. Below ~12 min there is no reason to suspect a hang.
BUILD_ISO_HEALTHY_MIN = 12
BUILD_ISO_WARN_MIN = 45


def find_token():
    tmp = os.environ.get("TEMP") or os.environ.get("TMP") or "/tmp"
    for name in ("ghcred.txt", "gh_token.txt"):
        path = os.path.join(tmp, name)
        if not os.path.exists(path):
            continue
        with open(path, encoding="utf-8", errors="ignore") as fh:
            for line in fh:
                if line.startswith("password="):
                    return line.strip().split("=", 1)[1]
    return None


TOKEN = find_token()


def api(path, raw=False):
    url = path if path.startswith("http") else API + path
    headers = {"Accept": "application/vnd.github+json"}
    if TOKEN:
        headers["Authorization"] = "token " + TOKEN
    req = urllib.request.Request(url, headers=headers)
    with urllib.request.urlopen(req, timeout=45) as resp:
        body = resp.read()
    if raw:
        return body
    return json.loads(body.decode("utf-8"))


def parse_ts(ts):
    """Parse a GitHub UTC timestamp into an epoch. Must use timegm, not
    mktime: mktime interprets the value in LOCAL time, which on GMT+8 shifts
    every timestamp by 8 hours and makes a 6-minute build look like 8 hours."""
    return calendar.timegm(time.strptime(ts, "%Y-%m-%dT%H:%M:%SZ"))


def fmt_duration(start, end):
    if not start:
        return "-"
    s = parse_ts(start)
    if end:
        mins = int(parse_ts(end) - s) // 60
        return f"{mins}m"
    return f"{int(time.time() - s) // 60}m (running)"


def list_runs(limit=8):
    data = api(f"/repos/{REPO}/actions/runs?per_page={limit}")
    runs = data.get("workflow_runs", [])
    print(f"{'RUN':>5}  {'TAG':<10} {'STATUS':<12} {'RESULT':<10} {'STARTED':<22} ID")
    for r in runs:
        print(f"{r['run_number']:>5}  {r.get('head_branch',''):<10} {r['status']:<12} "
              f"{str(r.get('conclusion')):<10} {r['created_at']:<22} {r['id']}")
    return runs


def job_of(run_id):
    jobs = api(f"/repos/{REPO}/actions/runs/{run_id}/jobs").get("jobs", [])
    return jobs[0] if jobs else None


def show_detail(run_id):
    run = api(f"/repos/{REPO}/actions/runs/{run_id}")
    print(f"Run #{run['run_number']}  tag={run.get('head_branch')}  sha={run.get('head_sha','')[:8]}")
    print(f"status={run['status']}  conclusion={run.get('conclusion')}")
    print(f"created={run['created_at']}  updated={run['updated_at']}")
    print()
    job = job_of(run_id)
    if not job:
        print("no job yet")
        return job
    print(f"Job: {job['name']}  {job['status']}  {job.get('conclusion')}")
    print(f"started={job.get('started_at')}  completed={job.get('completed_at')}")
    print()
    print(f"{'#':>3}  {'STEP':<34} {'STATUS':<12} {'CONC':<10} DURATION")
    for s in job.get("steps", []):
        print(f"{s['number']:>3}  {s['name']:<34} {s['status']:<12} "
              f"{str(s.get('conclusion')):<10} {fmt_duration(s.get('started_at'), s.get('completed_at'))}")

    # health check on the Build ISO stage
    for s in job.get("steps", []):
        if s["name"] == "Build ISO" and s["status"] == "in_progress":
            mins = (time.time() - parse_ts(s["started_at"])) // 60
            print()
            if mins < BUILD_ISO_HEALTHY_MIN:
                print(f"[OK]  Build ISO running {mins}m - within normal range (20-29m observed).")
                print("     -> Not a hang. Wait for the step to finish.")
            elif mins < BUILD_ISO_WARN_MIN:
                print(f"[WAIT] Build ISO running {mins}m - longer than the healthy {BUILD_ISO_HEALTHY_MIN}m floor.")
                print("     -> Grab the live log (--log) and look at the last live-build stage.")
            else:
                print(f"[SUSPECT] Build ISO running {mins}m - past the {BUILD_ISO_WARN_MIN}m warning line.")
                print("     -> Pull the live log, find the last printed stage, then cancel and retry.")
    return job


def fetch_log(run_id):
    """Fetch the job log. GitHub serves this as a plain text blob for a
    single job, but the run-level endpoint returns a ZIP archive. Handle
    both, and note that a running step has no log blob yet (HTTP 404)."""
    job = job_of(run_id)
    if not job:
        print("no job yet")
        return None
    jid = job["id"]
    for url in (f"{API}/repos/{REPO}/actions/jobs/{jid}/logs",
                f"{API}/repos/{REPO}/actions/runs/{run_id}/logs"):
        try:
            data = api(url, raw=True)
        except urllib.error.HTTPError as exc:
            print(f"  {url.rsplit('/', 2)[-2]} -> HTTP {exc.code} {exc.reason}")
            continue
        except Exception as exc:  # noqa: BLE001
            print(f"  {url} -> {exc}")
            continue
        if not data:
            continue
        if data[:2] == b"PK":
            import io
            import zipfile
            zf = zipfile.ZipFile(io.BytesIO(data))
            chunks = []
            for name in zf.namelist():
                if name.endswith(".txt"):
                    chunks.append(zf.read(name).decode("utf-8", errors="replace"))
            if chunks:
                return "\n".join(chunks)
            continue
        return data.decode("utf-8-sig", errors="replace")
    return None


def find_failures(text):
    """Extract the lines that actually explain a failure from a job log.

    GitHub annotates its own messages with ##[error]; the underlying shell
    error usually sits on the line just before, so keep that context too.
    """
    out = []
    lines = text.splitlines()
    for i, line in enumerate(lines):
        if "##[error]" in line:
            msg = line.split("##[error]", 1)[1].strip()
            # The annotation often carries no detail; the real message is
            # a few lines above, separated by ##[endgroup]/##[group]
            # markers, e.g. "verify.sh: Permission denied".
            if not msg or "Process completed with exit code" in msg:
                for j in range(i - 1, max(-1, i - 6), -1):
                    prev = lines[j].split("Z ", 1)[-1].strip()
                    if not prev:
                        continue
                    if prev.startswith("##[") or "Process completed" in prev:
                        continue
                    msg = f"{msg} <- {prev}" if msg else prev
                    break
            out.append(msg or "(no detail)")
        elif "Process completed with exit code" in line:
            out.append(line.split("Z ", 1)[-1].strip())
    # de-duplicate while preserving order
    seen = set()
    unique = []
    for item in out:
        if item not in seen:
            seen.add(item)
            unique.append(item)
    return unique


def tail_log(run_id, lines=80, show_failures=True):
    text = fetch_log(run_id)
    if not text:
        print("\n[no log available yet - GitHub serves job logs only after the step ends]")
        print("Tip: open the run page, or wait for the Build ISO step to finish, then re-run this command.")
        return
    if show_failures:
        fails = find_failures(text)
        if fails:
            print(f"\n===== failure lines ({len(fails)}) =====")
            for f in fails[-15:]:
                print("  " + f[:200])
    print(f"\n===== log tail ({len(text.splitlines())} lines total, last {lines}) =====")
    print("\n".join(text.splitlines()[-lines:]))


def watch(run_id, interval=60):
    print(f"watching run {run_id}; refresh every {interval}s (ctrl-c to stop)\n")
    while True:
        run = api(f"/repos/{REPO}/actions/runs/{run_id}")
        job = job_of(run_id)
        step = "?"
        for s in (job or {}).get("steps", []):
            if s["status"] == "in_progress":
                step = f"{s['name']} ({fmt_duration(s.get('started_at'), None)})"
                break
        print(f"[{time.strftime('%H:%M:%S')}] {run['status']}/{run.get('conclusion')}  current: {step}")
        if run["status"] == "completed":
            print("\n--- finished ---")
            show_detail(run_id)
            tail_log(run_id, 60)
            return
        time.sleep(interval)


def main():
    args = sys.argv[1:]
    run_id = None
    want_log = "--log" in args
    if "--run" in args:
        run_id = args[args.index("--run") + 1]
    if "--watch" in args:
        run_id = args[args.index("--watch") + 1]
        watch(int(run_id))
        return
    if run_id:
        show_detail(int(run_id))
        if want_log:
            tail_log(int(run_id))
        return
    list_runs()


if __name__ == "__main__":
    main()
