# Review — F1b The dock is its Thunderbolt node

Created: 2026-12-27 11:40 -06:00 · Edited: 2026-12-27 11:40 -06:00

**Reviewed:** commit `dd6b602` on `F1b/thunderbolt-identity`, by the adversarial reviewer in a fresh context, 2026-12-27, in the shared checkout under a no-checkout rule; it left `git status` clean. **Verdict: may merge after fixes.** No critical finding. All seven are answered below; one question it raised is still open and is the owner's to help close.

## What the reviewer ran

| Command | Output |
|---|---|
| `swift test` | `Executed 98 tests, with 0 failures`; floor 98 |
| `scripts/mutate.sh` M32, M33, M34, M35, M14, M21, M24 | all CAUGHT, with the failure counts the plan states |
| A differential fuzz of the `.usb` tracker against `origin/main`'s, 20,000 random sequences of 40 events | 0 mismatches on `state`, `dockLocationID`, `isOnDock`, `prime`, `apply` |
| 19 mutations of its own, the suite after each | 6 caught, 13 **escaped** (findings 1, 3, 5, and below) |
| `.build/debug/DockWatch`, about 15 s | `app.launch`, `thunderbolt.attached … controller=0x02 initial=true`, one `hold.on`, three volumes `dock=true` |
| A scratch release build, `strings` for the debug switch | absent from release, present in debug |

## Findings

| # | Severity | Finding | Answer |
|---|---|---|---|
| 1 | major | **The wiring F1b added could not fail a test.** Six mutations in `AppDelegate` and the monitor left the suite green; one of them left the fallback never docking. | **Fixed.** The decisions moved into `DockSession` (DockCore, pure): which tracker, whether an event is a dock change, what is a loss, a node at launch is not news. `AppDelegate` reports and posts. M36, M37, M38 killed. Two of the six remain untestable offline and rest on the live check: the monitor remembering a node for its detach, and the registry walk to the port (the live run logs `controller=0x02`). |
| 2 | minor | By Thunderbolt a pull reads "18 devices", not the plan's 17: the USB `0x122E` is now a device that went. | **Decided: 18 is right.** By Thunderbolt the dock is the node and all eighteen USB devices are things on it; the fallback still says 17. The probe's recorded order (six, the node, twelve) is now a test. |
| 3 | minor | The 30-second clock after a node event was untested; with it removed the controller was never forgotten. | **Fixed by tests**: the node leaving last, and an hour docked with no USB device then a pull. M39 and M40 killed. The code was correct. |
| 4 | minor | A node whose port cannot be read falls back to the USB device's location, which brings the defect and RR20 back. Not reachable on this Mac. | **Said, not removed.** The location is the only fact left in that case, so it stays; the menu now says the port could not be read. |
| 5 | minor | The problem line was one slot: other problems stuck until quit, and a log failure could erase the fallback line. | **Fixed.** `ProblemBoard`, one line per source, each cleared by its own next success; the fallback and monitor lines stand. M41 killed. |
| 6 | minor | A5 was "not in scope" in the plan, changed in the diff and closed "by reading". | **Fixed.** The plan's scope now names it; it is closed on M41, a test seen red. |
| 7 | minor | Evidence that did not reproduce: "18 devices `dock=true`" was 17; M33's catching test was misnamed; the Design named a type that does not exist. | **Corrected** in the plan. |

## Open after the review

**What the node does across sleep.** The probe saw a power pull, not a sleep. The reviewer found kernel lines at a sleep and a dark wake that suggest the node is re-enumerated, without the line a real pull has. If the node terminates at every sleep and returns at wake, the new build would log a `thunderbolt.detached` and `attached` pair per sleep and post "Dock connected" on waking from any sleep over 30 seconds, which the USB device never did. The probe is still watching; one sleep of over a minute with the dock attached answers it. **Not to be installed before that is read.**

## Escaped mutations left as they are

Two docks at once (`min` or `max` over nodes); the expiry clear in the Thunderbolt `apply` (equivalent); the mode guard there (the fallback is fed no node that matters, and `DockSession` now reports `isDock: false`); a loosened `acio` prefix. None has a trigger on this Mac.

-----

#AI/Claude
