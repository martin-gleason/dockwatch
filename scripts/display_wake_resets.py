#!/usr/bin/env python3
# Created: 2026-12-12 16:10 -06:00 · Edited: 2026-12-12 16:41 -06:00
"""Do the dock's resets coincide with the display waking? (RR4, learnings 2026-12-12)

    python3 scripts/display_wake_resets.py [--since "2026-12-12 18:00"] [events.jsonl]

Reads the app's log (default: the installed app's container log) and `pmset -g log`, which
keeps about a week. Prints every detach of the dock's own USB device inside the power log's
span, with the nearest "Display is turned on" line, then how many display wakes while docked
had a dock detach within 6 seconds. `--since` (local time) counts only from then on, for a
run that starts inside the week the power log holds. Read-only.
"""
import bisect, datetime as dt, json, os, re, subprocess, sys

args = sys.argv[1:]
since = None
if args[:1] == ["--since"]:
    since = dt.datetime.strptime(args[1], "%Y-%m-%d %H:%M").astimezone()
    args = args[2:]
log = args[0] if args else os.path.expanduser(
    "~/Library/Containers/com.martingleason.dockwatch/Data/Library/Logs/DockWatch/events.jsonl")
DOCK, NEAR = "Thunderbolt 4 Dock", 6
on, off, first = [], [], None
for line in subprocess.run(["pmset", "-g", "log"], capture_output=True, text=True, errors="replace").stdout.splitlines():
    m = re.match(r"(\d{4}-\d\d-\d\d \d\d:\d\d:\d\d) ([+-]\d{4}) \S+\s+(.*)", line)
    if not m:
        continue
    t = dt.datetime.strptime(m[1] + m[2], "%Y-%m-%d %H:%M:%S%z")
    if since and t < since:
        continue
    first = first or t
    if "Display is turned on" in m[3]:
        on.append(t)
    elif "Display is turned off" in m[3]:
        off.append(t)

state = []  # (time, docked) from the dock's own device
for line in open(log):
    try:
        e = json.loads(line)
    except ValueError:
        continue
    if e["subject"] == DOCK and e["kind"] in ("usb.attached", "usb.detached"):
        state.append((dt.datetime.fromisoformat(e["ts"].replace("Z", "+00:00")), e["kind"] == "usb.attached"))
detaches = [t for t, docked in state if not docked and t >= first]

def docked(t):
    i = bisect.bisect(state, (t, True)) - 1
    return i >= 0 and state[i][1]

def off_minutes(t):
    earlier = [o for o in off if o < t]
    return (t - earlier[-1]).total_seconds() / 60 if earlier else 0.0

print(f"power log from {first:%Y-%m-%d %H:%M}; {len(detaches)} dock detaches inside it")
for d in detaches:
    back = next((t for t, a in state if a and t > d), None)
    wake = min(on, key=lambda o: abs((o - d).total_seconds()), default=None)
    near = wake is not None and abs((wake - d).total_seconds()) <= NEAR
    gap = f"back after {(back - d).total_seconds():.1f} s" if back else "not back"
    note = f"display on {(wake - d).total_seconds():+.0f} s, after {off_minutes(wake):.0f} min off" if near else "no display wake near"
    print(f"  {d.astimezone():%m-%d %H:%M:%S}  {gap:22}  {note}")

wakes = [t for t in on if docked(t - dt.timedelta(seconds=NEAR))]
hits = [t for t in wakes if any(abs((d - t).total_seconds()) <= NEAR for d in detaches)]
print(f"display wakes while docked: {len(wakes)}; with a dock detach within {NEAR} s: {len(hits)}")
