# Review — F4c Dock-loss accounting

Created: 2026-12-12 16:25 -06:00 · Edited: 2026-12-12 16:25 -06:00

**Reviewed:** commits `a12a6c0` and `72fe172` on `F4c/dock-loss-accounting`, by the adversarial reviewer in a fresh context, 2026-12-12, from clean clones. The original checkout and the installed app were not touched; the installed app's log was read as the real-input corpus. **Verdict: may merge after fixes.** Nothing critical or major; four minors, all addressed in the follow-up commit.

## What the reviewer ran

| Command | Output |
|---|---|
| `scripts/mutate.sh` M5, M14, M17, M21, M22, M23, M24 | all CAUGHT: 1, 2, 4, 4, 2, 1, 1 failures / 1 test; `git status --porcelain` empty after |
| New counters against an unbounded count over the real log, at five instants | equal at each (283/0/1/4 at 2026-10-20T15:24:32Z, where the old 500-line seed read 177 devices lost) |
| `recent(since:atLeast:)` against a brute-force read of both files | 40 random two-file trials equal, multibyte UTF-8 split across steps included |
| `recent` on a file of exactly 524,288 bytes, 1.3 MB of junk, a torn last line, a FIFO, a symlink and a directory at either path | correct; the non-files refused without blocking |
| The real log replayed through the new tracker | all 70 `volume.disappeared` lines judged the dock's (the log marked 28) |
| Tracker sequences: dock before child, re-dock inside 30 s, expiry inside `apply`, a clock moved backwards | held |
| Launch seed, release build, synthetic logs of 2, 5 and 20 MB | 2.13 s, 11.9 s, 169 s (finding 2) |

## Findings and what was done

| # | Severity | Finding | Disposition |
|---|---|---|---|
| 1 | minor (correctness, test gap) | Restarting the 30 seconds at every USB event while the controller is empty passed the whole suite: every test applied the pull at one instant. | **Fixed**: `testUnrelatedEventsDoNotRestartTheClock` puts an iPhone on a built-in port at 20 s and expects the memory gone at 31 s. M25, killed. |
| 2 | minor (performance) | The launch seed re-decoded everything read so far at each 512 KB step, and every append scanned every mark: 169 s for a 20 MB day, on the main thread. Not reachable from the real log (busiest day 752 lines). | **Fixed**: each step is decoded once, its torn head carried to the next; stale marks are dropped from the front. 20 MB now 8.3 s, the cost of one decode. Never dropping marks, which also escaped, is M26, killed. |
| 3 | minor (process) | A3 was marked done, but nothing tests `AppDelegate`'s launch batch and no launch ran with the dock attached. | **Fixed**: A3 is open again, to close on the live launch check; the plan says so. |
| 4 | minor (contract) | The F4c note on RR20 sat in the Owner cell while the Mitigation cell still said the controller is cleared; and the 30-second window, which loosens a security mitigation, had no decision row. | **Fixed**: RR20's Mitigation cell rewritten; D39 proposed for the owner. |

## Escaped and left

Ignoring `atLeast` across steps in `EventStore.read` stays green. It needs 500 events spanning more than 512 KB, lines over 1 KB each, which nothing here writes. Not a finding, by the reviewer's own rule.

## Carried forward

- **A3** — the live launch check, with the dock attached.
- **O15** — the real pull through the rebuilt app: one notification that counts the volumes.
- **D39** — the 30-second window, for the owner.

-----

#AI/Claude
