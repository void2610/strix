#!/usr/bin/env python3
"""Allocate one iOS TestFlight build number; use only one active upload source."""
import datetime
import fcntl
import os
from pathlib import Path
import re
import sys
import tempfile

# Already accepted for Strix 1.0. Do not start below this, even on a fresh runner.
ACCEPTED_FLOOR = (202612171222, 0)
BUILD_TIMEZONE = datetime.timezone(datetime.timedelta(hours=9), "JST")


def parse(value):
    if not re.fullmatch(r"[1-9][0-9]*(?:\.[1-9][0-9]?)?", value):
        raise ValueError("expected a positive build number with an optional 1–99 suffix")
    parts = tuple(map(int, value.split(".")))
    return (parts[0], parts[1] if len(parts) == 2 else 0)


def allocate(state, now, floor="", requested=""):
    state.parent.mkdir(parents=True, exist_ok=True, mode=0o700)
    with state.with_suffix(".lock").open("a") as lock:
        fcntl.flock(lock, fcntl.LOCK_EX)
        latest = max(ACCEPTED_FLOOR, parse(floor) if floor else (0, 0))
        if state.exists():
            latest = max(latest, parse(state.read_text().strip()))
        if requested:
            number = parse(requested)
            if number <= latest:
                raise ValueError("requested build number is not above the previous build or floor")
        else:
            jst = now.astimezone(BUILD_TIMEZONE)
            candidate = (int(jst.strftime("%Y%m%d%H%M")), jst.second + 1)
            successor = (latest[0], latest[1] + 1) if latest[1] < 99 else (latest[0] + 1, 1)
            number = max(candidate, successor)
        value = f"{number[0]}.{number[1]}" if number[1] else str(number[0])
        with tempfile.NamedTemporaryFile(mode="w", dir=state.parent, delete=False) as temp:
            pending = Path(temp.name)
            try:
                temp.write(value + "\n")
                temp.flush()
                os.fsync(temp.fileno())
                os.replace(pending, state)
            finally:
                if pending.exists():
                    pending.unlink()
        return value


if __name__ == "__main__":
    directory = Path(os.environ.get("XDG_STATE_HOME") or Path.home() / ".local/state")
    try:
        print(allocate(
            directory / "strix/testflight-build", datetime.datetime.now(datetime.timezone.utc),
            os.environ.get("TESTFLIGHT_BUILD_FLOOR", ""), os.environ.get("BUILD_NUMBER", ""),
        ))
    except (OSError, ValueError) as error:
        print(f"TestFlight build numbering: {error}", file=sys.stderr)
        sys.exit(2)
