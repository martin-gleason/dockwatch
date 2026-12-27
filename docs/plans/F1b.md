# F1b — The dock is its Thunderbolt node

Created: 2026-12-27 10:05 -06:00 · Edited: 2026-12-27 13:10 -06:00

**Status:** built, reviewed (`docs/reviews/F1b.md`), merged and installed 2026-12-27; the live pull passed in the log · **Milestone:** MVP · **Owner:** agent · **Retrofit of:** F1 · **Delivers:** FR1, FR2 and FR5 as they were meant, through D31 pulled into MVP (D43)

Learning level 5% (D6); every task is `owner: agent`. A defect in shipped behaviour, but the fix changes how FR2 recognises the dock and lands a v1.5 decision early, so it waits at a gate (G10) and is not started as a plain defect fix.

## The defect, as the log has it

The app decides "docked" from one USB device, `0x1532:0x122E` "Thunderbolt 4 Dock", which sits on the dock's USB 2 side (`DockIdentity`, `DockTracker.state`). RR14 named this on 2026-10-18 and F3 accepted it on the reasoning that the device only flickers for seconds. On 2026-12-26 it did not come back.

| Time (CST) | `events.jsonl` and `pmset -g log` |
|---|---|
| 2026-12-26 11:42:28 | display on after 5 min off |
| 11:42:29 | the whole dock USB tree detaches in 50 ms; `hold.off` |
| 11:42:32 → 11:43:29 | the USB 3 side returns (hubs, LAN, drive bridge), three volumes remount. The USB 2 root hub, `0x122E`, the Chroma, the watch cable and the keyboard chain never do |
| 14:03:25 | first idle sleep; 17 dark wakes follow, 4 of them `acdetach` |
| 23:23:29 | at a dark wake: USB 3 side and three volumes gone; back 53 s later, volumes 6 to 27 min later |
| 2026-12-27 09:47:50 | at the full wake: the same loss again |

Read 2026-12-27 09:55, 22 hours on: `ioreg -p IOUSB` shows only the USB 3 side under controller `0x02`; `system_profiler SPThunderboltDataType` shows the dock connected at 40 Gb/s; `pmset -g assertions` shows no DockWatch hold; the app (pid 4195) is running with the toggle on.

What followed from the one wrong answer:

1. **The hold was released while the dock was attached**, and stayed released. The Mac went back into the sleep loop the hold exists to stop, and lost the drives twice.
2. **The controller was forgotten once it emptied for more than 30 seconds** (D39), which the 23:23 loss did (53 s). That loss was still marked `dock=true`; everything after it was not, so the morning loss is not in the counters and raised no notification. (Corrected 2026-12-27: the first draft said both losses went unmarked.)
3. **The Dock Volumes menu was empty** with three dock drives mounted (`AppDelegate.dockVolumes` needs `tracker.dockLocationID`).
4. **A launch in this state never docks at all.**

## What the registry offers (read 2026-12-27, dock half-dead)

- The dock is an `IOThunderboltSwitch` (class `IOThunderboltSwitchIntelJHL8440`) with `"Device Vendor ID" = 5426` (`0x1532`), `"Device Model ID" = 4654` (`0x122E`), `"Device Model Name" = "Thunderbolt 4 Dock"`, a stable `"UID"`, `"Depth" = 1`. It is present now, with the USB 2 side gone.
- Its registry path runs through `acio2`. The dock's USB devices are **not** below it: they hang off the Mac's own controller `usb-drd2` → `AppleT6000USBXHCI@02000000`, top byte `0x02`. The pairing is the port number (`acio2` ↔ `usb-drd2` ↔ `0x02`), not ancestry.
- So D31's wording, "judge membership below that node", cannot be built as written. What can: the Thunderbolt node says the dock is here and which port it is on; the controller byte for that port says which USB devices are its own. D43 restates D31 with that correction.

**Not known yet:** whether the Thunderbolt node itself leaves and returns at each of the dock's resets (its registry ID today is close to the IDs of the USB hubs that re-attached at 09:47:53, which suggests it does), and whether a sandboxed app may match `IOThunderboltSwitch`. T1 finds out before anything is built on either.

## What the user gets

- **Docked means the Thunderbolt node is present.** The hold, the ring, the counters, `dock=true` and the Dock Volumes menu all follow that. Half the dock's USB tree can vanish and the Mac stays held.
- A launch with the USB 2 side already gone is docked.
- When the USB 2 side goes and the node stays, the existing loss notification fires for the devices that went ("Dropped from the dock: …"), not "Dock disconnected".
- Two new log lines, `thunderbolt.attached` and `thunderbolt.detached`, with the node's UID. They also answer an open diagnostic question: is a dock reset the Thunderbolt link dropping, or only the USB controllers inside the dock?

Nothing here stops the dock resetting. The app still only holds an assertion on the Mac.

## Design

- **`ThunderboltNode`** (DockCore, plain values): vendor, model, UID, registry ID, controller byte.
- **`ThunderboltMonitor`** (DockCore, IOKit, shaped like `USBMonitor`): first-match and terminated notifications on `IOThunderboltSwitch`, one initial event per node already present, no timer (NFR2). It reads the four properties and walks the parents to the `acio<N>` entry for the controller byte.
- **`DockIdentity.matches(_: ThunderboltNode)`**: same two numbers, read from the Thunderbolt node. The USB match stays, used only by the fallback below.
- **`DockTracker`** gains `apply(_: ThunderboltEvent, at:)`. `state` is "a matching Thunderbolt node is present". `dockLocationID` becomes the controller from that node. The 30-second memory (D39) and the whole-launch-batch judgement stay, keyed on the node leaving. Still pure; time passed in.
- **`AppDelegate`**: the Thunderbolt monitor starts before the USB monitor, so the launch batch is judged against a known dock. `handle(ThunderboltEvent)` is where `policy.apply(.dockChanged)`, the arrival announcement and `losses.dockDetached()` now fire; `handle(USBEvent)` keeps only the per-device paths. `dockVolumes()` reads the tracker's controller as before.
- **Fallback.** If the Thunderbolt monitor fails to start, the tracker runs on the USB device as it does today and the menu's problem line says so. A dock the app cannot see by Thunderbolt must not mean a dock never held.
- **RR14's policy is unchanged:** the hold follows the tracker exactly, no grace period. If the node blinks for four seconds at a reset, the log shows `hold.off` / `hold.on` four seconds apart, as it does today.

## Decisions asked for at the gate (all three ratified as recommended, 2026-12-27)

| ID | Question | Agent's recommendation |
|---|---|---|
| D43 | D31 lands in MVP, corrected: the dock is its Thunderbolt node; membership is the USB controller paired with that node's port. FR2 says "recognised by its USB vendor and product ID"; this is a delta to it. | Yes |
| D43, second half | Is the USB device `0x122E` alone, with no Thunderbolt node, a dock? | **No.** That is what D31 and RR20 asked for (a USB gadget with the dock's IDs cannot pass), and this dock on this Mac is always USB4. The cost: on a cable that carries USB only, the app would say "not connected". |
| D44 | Two log kinds beyond FR3's list, `thunderbolt.attached` and `thunderbolt.detached`. | Yes; droppable without touching the rest |

## Tasks

Serial: T2 to T4 all meet in `DockTracker` and `AppDelegate`.

### F1b-T1 — What the Thunderbolt node does (a probe, no product code)

Owner: agent · Delivers nothing user-visible (foundational) · Checkpoint, each recorded in this file before T2 starts:

- a sandboxed, hardened, ad-hoc signed probe built like the app matches `IOThunderboltSwitch`, prints the Razer node's vendor, model and UID, and derives controller `0x02`. If the sandbox refuses, the plan stops here and returns to the owner;
- the same probe left watching through one pull of the cable by the owner and, if one happens, one reset: does the node terminate, and how long before the first USB device;
- whether `acio<N>` → controller byte holds on the Mac's other two ports (read from the registry; nothing needs plugging in).

### F1b-T2 — The tracker follows the node, pure

Owner: agent · Checkpoint: `swift test` — the 2026-12-26 11:42 sequence as a recorded fixture (real log lines for USB and volumes, the node's events from T1's findings): the tracker stays docked through it, `HoldPolicy` never releases, and the three volumes of the 23:23 loss are judged the dock's. A launch batch with no `0x122E` USB device and the node present is docked. The existing pull fixture still reads `dockDisconnected(devices: 17, volumes: 4)`.

### F1b-T3 — The monitor and the wiring

Owner: agent · Checkpoint: from the rebuilt installed app with the dock attached: the ring is in colour, `hold.on` follows `app.launch`, `pmset -g assertions | grep DockWatch` shows the hold, the three volumes are under Dock Volumes, and every device on controller `0x02` is logged `dock=true`. The owner pulls the cable: `hold.off` within five seconds (FR5), one "Dock disconnected" banner.

### F1b-T4 — The fallback and the log lines

Owner: agent · Checkpoint: with the monitor's start forced to fail in a debug build, the app docks on the USB device and the menu says why; `thunderbolt.attached` appears at launch and at a re-dock (dropped if D44 is not ratified).

## Mutations (proposed; run before the review)

| ID | Break | Caught by |
|---|---|---|
| M32 | `state` from the USB device again (the defect) | the 2026-12-26 fixture |
| M33 | Match the Thunderbolt node on vendor alone | `ThunderboltDockTests.testOnlyTheDocksNodeDocks` |
| M34 | Take the controller from the USB device, not the node | the launch with no `0x122E` device |
| M35 | A USB `0x122E` with no node counts as docked (outside the fallback) | the spoof test, RR20 |

M27 to M31 are on the open F9 branch; these start after them.

## Not in scope

- A menu line or icon state for "docked, USB 2 side missing". FR1 names three states. If wanted, a `D<n>`.
- Any grace period on the hold (RR14's policy stands).
- Bringing the missing side back. Only a replug has ever done it, and the app cannot replug.
- Why the dock resets at a display wake (D38, O22). Arm B was never read and its window has left the power log; it has to be run again.
- A6, A7. (A5 came into scope with the fallback's menu line: review, findings 5 and 6.)

## Risks touched

RR14 (this is its fix), RR20 (closed by the second half of D43 if ratified as recommended), RR4 (unchanged: the dock still resets), RR12 (the sandbox, for a new IOKit class; T1).

## Order against F9

F9 (PR #22) is open and edits `AppDelegate.handle(USBEvent)` and the register. This branch is cut from `main` without it. F9 merges first and this is rebased on it; the arrival announcement then moves to `handle(ThunderboltEvent)` with the dock-changed path.

## Evidence required before the review

| Check | How |
|---|---|
| T1 | the probe's output pasted here, with the entitlements it was signed with |
| T2 | `swift test` summary line; floor raised; `scripts/mutate.sh M32` to `M35`, each seen red |
| T3 | the lines after `app.launch` in `events.jsonl`; `pmset -g assertions`; the owner's report of the banner and the menu |
| The defect itself | if the USB 2 side is ever gone again with the new build installed: `pmset -g assertions` still shows the hold. It cannot be produced on demand; the fixture stands in until then |
| NFR7 | `grep -rn "import AppKit" Sources/DockCore` empty |

## Evidence

2026-12-27.

| Check | Result | How |
|---|---|---|
| T1: a sandboxed app can see the node | **pass** — `sandbox container: com.martingleason.dockwatch.tbprobe`; `match IOThunderboltSwitch attach: kr=0`; `TB attach id=0x100065211 vendor=0x1532 model=0x122e uid=0x8087a781c9203800 depth=1 name=Thunderbolt 4 Dock port=acio2`; the Mac's three own ports listed beside it (`vendor=0x0001`, `acio0` to `acio2`) | a scratch probe, hardened, ad-hoc signed with `Resources/DockWatch.entitlements` (App Sandbox only), run 10:25; not kept in the repository |
| T1: the port pairing on all three ports | **pass** — `acio0`, `acio1`, `acio2` beside `usb-drd0`, `usb-drd1`, `usb-drd2`, whose controllers are `AppleT6000USBXHCI@00000000`, `@01000000`, `@02000000` | `ioreg -p IOService -w0 -l`, the `+-o` lines |
| T1: what the node does when the dock loses power | **seen** — the owner pulled the dock's power cable at 11:16:41 and restored it 21 s later. The node terminated 69 ms after the first USB detach, after the USB 3 side and before the USB 2 side; it came back first, 0.2 s before the first USB device and 1.1 s before the USB `0x122E`, with a new registry ID (`0x100067657`) and the same UID. Every USB detach and attach of the dock sat within 160 ms of the node leaving and within 16 s of it returning | the probe's log, 17:16:38Z to 17:17:19Z; the app's `hold.off` 17:16:41.495Z and `hold.on` 17:17:03.993Z agree |
| T1: what the node does across a sleep | **seen: nothing.** The Mac slept 12:31:00 to 12:34:59 (`pmset sleepnow`; one sleep of four minutes, no dark wake inside it, full wake from the trackpad). The probe, alive throughout, recorded no Thunderbolt and no USB event; the installed app logged `system.sleep`, `system.wake` and the re-applied `hold.on`, and no detach. So a plain sleep does not make the node leave, and the new build will not log a pair or post "Dock connected" for one. Two earlier tries (the display off for 68 s at 11:52, and for one second at 12:23) were not sleeps: the power log has no `Entering Sleep` for either | the probe's log; `pmset -g log`; `events.jsonl` 18:30:55Z to 18:34:59Z |
| T1: what the node does at one of the dock's own resets | **not yet seen.** The probe watches until 22:26 | the probe's log |
| T2: whole suite | **pass** — `Executed 98 tests, with 0 failures`; floor raised 88 → 98 | `swift test` |
| T2: the 2026-12-26 sequence | **pass** — docked and held through the loss and at 23:23, with the node staying and with the node gone for the 3.4 s of the reset; the same sequence in the fallback loses the hold, as the installed app did | `swift test --filter ThunderboltDockTests` |
| M32 state from the USB device (the defect) | **run** — 4 failures / 1 test | `scripts/mutate.sh M32` |
| M33 node matched on vendor alone | **run** — 2 failures / 1 test | `scripts/mutate.sh M33` |
| M34 controller from the USB device | **run** — 3 failures / 1 test | `scripts/mutate.sh M34` |
| M35 the USB numbers alone count | **run** — 2 failures / 1 test | `scripts/mutate.sh M35` |
| M14, M21, M24 after their code moved | **run** — 2, 4 and 1 failures / 1 test | `scripts/mutate.sh M14` · `M21` · `M24` |
| T3, debug build, dock attached, 11:23 | **pass** — `app.launch pid=47783`, then `thunderbolt.attached Thunderbolt 4 Dock controller=0x02 initial=true uid=0x8087a781c9203800`, all 17 devices then on controller `0x02` `dock=true` (the T1000-E was not attached), the serial adapter and MagSafe charger on the other controllers unmarked, `hold.on`, three volumes `dock=true`; two DockWatch assertions in `pmset -g assertions` (this and the installed app's) | `.build/debug/DockWatch` for six seconds, its stderr; killed, `pgrep` empty |
| T4, the fallback forced | **pass in the log** — `Thunderbolt monitor failed to start`, then the launch as before F1b: 17 devices, the USB `0x122e` among them, `dock=true`, `hold.on`. **The menu's line was not read**: the script could not open the debug build's menu | `DOCKWATCH_NO_THUNDERBOLT=1 .build/debug/DockWatch` (debug builds only) |
| The review's findings (`docs/reviews/F1b.md`) | **fixed** — `Executed 108 tests, with 0 failures`; floor 98 → 108; the wiring's decisions in `DockSession`, the problem lines in `ProblemBoard` | `swift test` |
| M36 a node at launch is news · M37 the fallback stays by Thunderbolt · M38 the USB `0x122E` exempt from loss · M39 no clock after a node event · M40 the clock runs while docked · M41 any success clears every problem line | **run** — 1, 3, 1, 1, 1, 1 failures / 1 test each | `scripts/mutate.sh M36` to `M41` |
| After the fixes, debug build, 11:39 | **pass** — `thunderbolt.attached … controller=0x02 initial=true`, 17 devices `dock=true`, `hold.on` | `.build/debug/DockWatch` for five seconds; killed, `pgrep` empty |
| A pull by Thunderbolt reads **18 devices** (17 in the fallback) | decided in the review, finding 2; tested | `DockSessionTests.testAPullByThunderboltCountsEveryUSBDevice` |
| T3 from the installed app, merged build, 12:47 | **pass** — `app.quit pid=4195 held=true`, `app.launch pid=73440`, `thunderbolt.attached Thunderbolt 4 Dock controller=0x02 initial=true`, 17 of 19 USB devices `dock=true` (the serial adapter and the MagSafe charger on the Mac's own ports unmarked), `hold.on` 7 ms after the launch line, three volumes `dock=true`; `pmset -g assertions` shows pid 73440's hold | `scripts/build-app.sh --install` on `main` at `4a6d881`, `open`, then the lines after `app.launch` in `events.jsonl` |
| The owner's pull of the Thunderbolt cable, installed app, 12:50:31 | **pass in the log** — 17 `usb.detached` in 160 ms, all `dock=true`; `thunderbolt.detached` at 12:50:31.757 and `hold.off` 2 ms later (FR5 allows five seconds); three `volume.disappeared` `dock=true` 0.2 s after; a notification presented at 12:50:34. Back 34 s later: `thunderbolt.attached` 12:51:05.530, `hold.on` 1 ms later, "Dock connected" presented at 12:51:05.779 (an absence over 30 s, D40), 17 devices `dock=true`, three volumes remounted by 12:51:29. The probe saw the same pair, with a new registry ID. The owner, the same afternoon: "the banner said 17 devices and 3 volumes", which is the 17 the log has. (The plan's "18" was the fixture's tree; this dock had 17 USB devices on it.) | `events.jsonl` 18:50:31Z to 18:51:29Z; `log show` for `usernoted`; the probe's log |

**Where the build stands:** merged 2026-12-27 (pull request 23), installed and checked live with the owner's pull. Still unseen: the node at one of the dock's own resets, and at a sleep with dark wakes in it.

**A deviation, said plainly:** T2 was built before T1's third check. The plan said all three first. The check that could have stopped the plan (the sandbox) passed; the third decides only which of T2's two fixtures is the true one, and both are tested.

-----

#AI/Claude
