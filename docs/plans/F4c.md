# F4c — Dock-loss accounting

Created: 2026-12-12 16:20 -06:00 · Edited: 2026-12-12 16:04 -06:00

**Status:** in progress 2026-12-12 · **Milestone:** MVP · **Owner:** agent · **Retrofit of:** F4 · **Delivers:** the counts and notifications FR4, FR6, D27 and D28 already promise

A defect fix, no gate (CLAUDE.md § Authorization). Found by the session-start adversarial review of 2026-12-12 and by reading the installed app's log. Owner, 2026-12-12: "Start with the f4 retrofit". Three tasks, run serially: all three meet in `AppDelegate` and two share `DockTracker`.

## The defects

1. **Volumes lost with the dock are not the dock's.** The tracker forgets the dock's controller the moment the last USB device on it detaches (C3-T3). DiskArbitration reports the volumes 20 ms to 1.5 s later, so they carry no `dock=true`, the "volumes lost" counter reads 0, and the notification says "0 volumes went with it". `DockPullFixtureTests` asserted `volumes: 0` as the right answer.
2. **The 24-hour counters read a 500-event ring.** A busy day has more than 500 events, so in-window events fall out, while running and after a relaunch (the seed is the last 500 lines).
3. **Children that enumerate before the dock's own device are logged without `dock=true`** — at launch (A3) and at every re-dock. Their detaches, if they drop again before the dock device arrives, are not counted.

## The fix

- **F4c-T1 (owner: agent) — the controller is remembered for 30 seconds after it empties**, then forgotten. One rule covers defect 1 and the re-dock half of defect 3: the volumes of a pull arrive inside it, and a dock that resets comes back inside it (observed returns: 1.4 to 12.7 s). Time is passed in, so the tracker stays pure. The volume judgement moves from `AppDelegate` into `DockTracker`. The fixture gains the four volumes after the pull and now expects `dockDisconnected(devices: 17, volumes: 4)`.
- **F4c-T2 (owner: agent) — the counters keep their own marks**, one per counted event, pruned by time and not by the ring's size; the ring stays at 500 for the timeline. At launch the seed is every line of the last 24 hours (and at least 500), read backwards from the end of the log and into the previous file when the current one is younger than a day.
- **F4c-T3 (owner: agent) — the launch batch is judged after all of it is applied** to the tracker, so the order IOKit lists devices in no longer matters (A3).

## What this does not fix

- A re-dock slower than 30 seconds still logs its early children unmarked. Exact membership needs the dock's Thunderbolt ancestry (D31, v1.5).
- For 30 seconds after an undock, a different device on the same controller is taken for the dock's (and for as long as it then stays). This loosens C3-T3 by that window; RR20 says so.
- Lines already in the log are not rewritten. The log is append-only.
- The dock resetting itself while the Mac is held awake. This retrofit makes the log count those resets correctly; it does not stop them, and nothing in the app can.

## Mutations

| ID | Break | Caught by |
|---|---|---|
| M14 (re-pointed) | Judge by the live dock only | `DockPullFixtureTests.testRecordedPullCountsEveryChild` |
| M17 (re-pointed) | Never forget the controller | `DockPullFixtureTests.testControllerIsForgottenOnceEmpty` |
| M21 | Forget the controller at once (defect 1) | `DockPullFixtureTests.testVolumesAfterThePullAreTheDocks` |
| M22 | Cap the counter marks at the ring's size (defect 2) | `EventQueryTests.testCountersSurviveABusyDay` |
| M23 | Seed from the current file only | `EventStoreTests.testRecentReachesIntoThePreviousFile` |
| M24 | Judge the launch batch as it arrives (A3) | `DockPullFixtureTests.testLaunchBatchIsJudgedWhole` |

## Evidence

Filled in as each check is run.

| Check | Result | How |
|---|---|---|

-----

#AI/Claude
