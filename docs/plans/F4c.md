# F4c — Dock-loss accounting

Created: 2026-12-12 16:04 -06:00 · Edited: 2026-12-16 20:05 -06:00

**Status:** built and reviewed 2026-12-12 (`docs/reviews/F4c.md`, may merge after fixes; all four findings in); the live pull remains the owner's · **Milestone:** MVP · **Owner:** agent · **Retrofit of:** F4 · **Delivers:** the counts and notifications FR4, FR6, D27 and D28 already promise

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
- The app's handling of the launch batch (`AppDelegate.launchBatch`) has no offline test; A3 stays open until it is seen with the dock attached.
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

2026-12-12.

| Check | Result | How |
|---|---|---|
| Whole suite | **pass** — `Executed 77 tests, with 0 failures`; floor raised 70 → 77 | `swift test` |
| The pull, then its four volumes 1.5 s later | **pass** — all four judged the dock's; flush `dockDisconnected(devices: 17, volumes: 4)` | `swift test --filter testVolumesAfterThePullAreTheDocks` |
| M21 forget at once (the defect) | **killed** — 4 failures / 1 test | `scripts/mutate.sh M21` |
| M22 marks capped at the ring | **killed** — 3 failures / 1 test. **Escaped first**: the test had 352 counted events, fewer than the ring's 500; it now has 702 | `scripts/mutate.sh M22` |
| M23 current file only | **killed** — 1 failure / 1 test | `scripts/mutate.sh M23` |
| M24 judge the launch batch as it arrives | **killed** — 1 failure / 1 test | `scripts/mutate.sh M24` |
| M25 restart the clock at every event · M26 never drop a mark (both the reviewer's, both escaped before their tests) | **killed** — 1 failure / 1 test each | `scripts/mutate.sh M25` · `M26` |
| Launch seed of a 20 MB log, every line inside the day (115,000 lines), release build | 8.3 s, the cost of decoding it once; 169 s before the review's finding 2 was fixed. The real log's busiest day is 752 lines | a scratch test timing `recent(since:atLeast:)`; deleted after |
| M5, M14, M17 after their lines moved | **killed** — 1, 2 and 4 failures / 1 test | `scripts/mutate.sh M5` · `M14` · `M17` |
| The installed app's own log, replayed through the new tracker | all 70 `volume.disappeared` lines judged the dock's, where the log marked 28; of 1190 non-launch attaches on the dock's controller, 989 judged the dock's, where the log marked 803 | a scratch test decoding `events.jsonl` with `EventLine.decode` and applying each USB line with its own timestamp; deleted after. Approximate for attaches: registry IDs are not in the log |
| Debug binary starts and logs | **pass** — `app.launch pid=87132 toggle=on`, then the launch power line | `.build/debug/DockWatch`, four seconds, dock unplugged |
| Launch with the dock attached, installed app, 2026-12-16 20:02 (A3) | **pass** — all 18 devices on the dock's controller logged `dock=true`, the 11 listed before the dock's own device (`0x122e`) among them; the MagSafe charger on another controller unmarked; the three volumes `dock=true`; `hold.on` 5 ms after the launch line | quit and reopen `~/Applications/DockWatch.app`, then the lines after `app.launch pid=96165` in `events.jsonl`; `pmset -g assertions` shows pid 96165's hold |
| The owner's pull of the dock's cable, installed app, 2026-12-16 20:04:59, as the log has it | **pass in the log** — 18 `usb.detached` in 78 ms, all `dock=true`; the three volumes gone 27 ms later, each `volume.disappeared` with `dock=true`; `hold.off` when the dock's own device left. The notification's text and the counters line are the owner's to report | the lines after `app.launch pid=96165` in `events.jsonl` |

**Not yet confirmed:** what the notification and the counters line said at that pull. The owner's check, from a rebuilt installed app (`scripts/build-app.sh --install`) with the drives mounted: pull the dock's cable — one notification, "Dock disconnected: N devices and 3 volumes went with it"; reopen the menu — the counters line reads 3 volumes lost; `grep volume.disappeared` in the log shows `"dock":"true"` on each. This is the dock-pull half of O15.

-----

#AI/Claude
