#!/bin/zsh
# Created: 2026-10-18 11:14 -05:00 · Edited: 2026-12-16 20:31 -06:00
# Harness `mutate` (C1-T4): apply a named break from the register, run the test that must
# catch it, restore the file. Exit 0 = caught (the test went red), 1 = ESCAPED (stayed
# green), 2 = the mutation could not be applied.
#
# Usage: scripts/mutate.sh M4
#
# The table below is kept in step with docs/plans/00-register.md § Mutations (M).
# Columns: id | file | sed expression that applies the break | swift test --filter
set -u
cd "$(dirname "$0")/.."
id=${1:?usage: scripts/mutate.sh <M-id>}

table='
M1|Sources/DockCore/HoldPolicy.swift|s/docked = present/docked = true/|HoldPolicyTests/testUndockReleasesHold
M2|Sources/DockCore/HoldPolicy.swift|s/toggle && docked/docked/|HoldPolicyTests/testToggleOffNeverHolds
M3|Sources/DockCore/EventStore.swift|s/O_APPEND/O_TRUNC/|EventStoreTests/testAppendPreservesPriorLines
M4|Sources/DockCore/DockIdentity.swift|s/ && device.productID == productID//|DockIdentityTests/testRazerMouseIsNotTheDock
M5|Sources/DockCore/EventQuery.swift|s/where m.ts >= cutoff/where true/|EventQueryTests/testWindowExcludesOldEvents
M12|Sources/DockCore/LossCoalescer.swift|s/= dockWentAway \? .dockDisconnected/= false ? .dockDisconnected/|LossCoalescerTests/testDockPullIsOneSummary
M6|Sources/DockCore/HoldPolicy.swift|s/reapply: true\)/reapply: false)/|HoldPolicyTests/testWakeWhileDockedReasserts
M7|Sources/DockCore/DockMembership.swift|s/controllerShift: UInt32 = 24/controllerShift: UInt32 = 0/|DockMembershipTests/testSiblingHubIsOnTheDock
M9|Sources/DockCore/VolumeEjector.swift|s/if isBusy\(status\), let path/if false, let path/|VolumeEjectorLiveTests/testBusyVolumeIsRefusedAndNamed_thenEjectsWhenFree
M10|Sources/DockCore/EjectMenuModel.swift|s/showUnmounted = true/showUnmounted = false/|EjectMenuModelTests/testSuccessfulEjectStaysVisibleAfterUnmount
M11|Sources/DockCore/EjectMenuModel.swift|s/results.removeValue\(forKey: bsdName\)/_ = bsdName/|EjectMenuModelTests/testRemountClearsResult
M13|Sources/DockCore/RingMotion.swift|s/movesWhenIdle = false/movesWhenIdle = true/|RingMotionTests/testStillByDefault
M14|Sources/DockCore/DockState.swift|s/dockLocationID \?\? remembered\(at: now\)/dockLocationID/|DockPullFixtureTests/testRecordedPullCountsEveryChild
M15|Sources/DockCore/EventStore.swift|s/noFollow = O_NOFOLLOW/noFollow: Int32 = 0/|EventStoreTests/testSymlinkAtLogPathIsRefusedNotFollowed
M16|Sources/DockCore/EventStore.swift|s/if try !endsWithNewline\(fd\)/if false/|EventStoreTests/testOversizedTrailingLineDoesNotBlankTheTail
M17|Sources/DockCore/DockState.swift|s/>= remember \{ return nil \}/>= .infinity { return nil }/|DockPullFixtureTests/testControllerIsForgottenOnceEmpty
M18|Sources/DockCore/Event.swift|s/Self.plain\(subject\)/subject/|EventStoreTests/testSubjectsAreMadePlainOnWriteAndOnRead
M20|Sources/DockCore/HoldPolicy.swift|s/defaultToggle = true/defaultToggle = false/|HoldPolicyTests/testFreshPolicyHoldsWhenDocked
M19|Sources/DockCore/EventStore.swift|s/nonBlocking = O_NONBLOCK/nonBlocking: Int32 = 0/|EventStoreTests/testFifoAtLogPathIsRefusedWithoutBlocking
M21|Sources/DockCore/DockState.swift|s/remember: TimeInterval = 30/remember: TimeInterval = 0/|DockPullFixtureTests/testVolumesAfterThePullAreTheDocks
M22|Sources/DockCore/EventQuery.swift|s/marks.removeFirst\(.*\)$/marks = Array(marks.suffix(capacity))/|EventQueryTests/testCountersSurviveABusyDay
M23|Sources/DockCore/EventStore.swift|s/\{ \[current, previous\] \}/{ [current] }/|EventStoreTests/testRecentReachesIntoThePreviousFile
M24|Sources/DockCore/DockState.swift|s/judgesLaunchBatchWhole = true/judgesLaunchBatchWhole = false/|DockPullFixtureTests/testLaunchBatchIsJudgedWhole
M25|Sources/DockCore/DockState.swift|s/else if emptiedAt == nil \{ emptiedAt = now \}/else { emptiedAt = now }/|DockPullFixtureTests/testUnrelatedEventsDoNotRestartTheClock
M26|Sources/DockCore/EventQuery.swift|s/marks.removeFirst\(.*\)$/_ = cutoff/|EventQueryTests/testCountersSurviveABusyDay
M27|Sources/DockCore/ArrivalAnnouncer.swift|s/if let leftAt, now.timeIntervalSince\(leftAt\) <= quiet \{ return nil \}/_ = leftAt/|ArrivalAnnouncerTests/testAQuickReturnIsSilent
M28|Sources/DockCore/ArrivalAnnouncer.swift|s/timeIntervalSince\(leftAt\) <= quiet/timeIntervalSince(leftAt) < quiet/|ArrivalAnnouncerTests/testTheBoundaryIsThirtySeconds
M29|Sources/DockCore/ArrivalAnnouncer.swift|s/leftAt = now$/leftAt = leftAt ?? now/|ArrivalAnnouncerTests/testEachAbsenceIsMeasuredFromItsOwnLeave
M30|Sources/DockCore/ArrivalAnnouncer.swift|s/pending = \(name, now\)/pending = nil/|ArrivalAnnouncerTests/testADockThatWakesTheMacIsAnnouncedAtTheWake
M31|Sources/DockCore/ArrivalAnnouncer.swift|s/, now.timeIntervalSince\(pending.at\) <= wakeGrace else/ else/|ArrivalAnnouncerTests/testAnArrivalLongBeforeTheWakeIsNotAnnounced
M32|Sources/DockCore/DockState.swift|s/case .thunderbolt: return nodes.isEmpty/case .thunderbolt: return present.isEmpty/|ThunderboltDockTests/testHoldSurvivesTheUSB2SideLeaving
M33|Sources/DockCore/DockIdentity.swift|s/node.vendorID == vendorID && node.modelID == productID/node.vendorID == vendorID/|ThunderboltDockTests/testOnlyTheDocksNodeDocks
M34|Sources/DockCore/DockState.swift|s/if identifiedBy == .thunderbolt, let c/if identifiedBy == .usb, let c/|ThunderboltDockTests/testLaunchWithoutTheUSBDockDeviceIsDocked
M35|Sources/DockCore/DockState.swift|s/if identifiedBy == .usb, identity.matches\(device\)/if identity.matches(device)/|ThunderboltDockTests/testAUSBDeviceWithTheDocksNumbersIsNotTheDock
M36|Sources/DockCore/DockSession.swift|s/dockChanged: changed && !e.initial,/dockChanged: changed,/|DockSessionTests/testANodeFoundAtLaunchIsNotNews
M37|Sources/DockCore/DockSession.swift|s/thunderboltWatched \? .thunderbolt : .usb/thunderboltWatched ? .thunderbolt : .thunderbolt/|DockSessionTests/testAPullInTheFallbackCountsSeventeen
M38|Sources/DockCore/DockSession.swift|s/let isDockItself = tracker.identifiedBy == .usb && tracker/let isDockItself = tracker/|DockSessionTests/testTheUSBDockDeviceIsADeviceByThunderboltAndTheDockInTheFallback
M39|Sources/DockCore/DockState.swift|s/noteWhetherEmpty\(at: now\)   \/\/ the node/_ = now   \/\/ the node/|DockSessionTests/testTheControllerIsForgottenWhenTheNodeLeavesLast
M40|Sources/DockCore/DockState.swift|s/let empty = state == .undocked && /let empty = /|DockSessionTests/testTheClockDoesNotRunWhileDocked
M41|Sources/DockCore/DockSession.swift|s/lines\[source\] = nil \}/lines = [:] }/|ProblemBoardTests/testALogWriteClearsOnlyTheLogLine
M8|Sources/DockCore/EventStore.swift|s/try FileManager.default.moveItem\(at: url, to: rotatedURL\)/try FileManager.default.removeItem(at: url)/|EventStoreTests/testRotationKeepsExactlyOnePreviousFile
'

row=$(printf '%s\n' "$table" | grep -E "^${id}\|")
if [[ -z "$row" ]]; then echo "mutate: no row for $id in scripts/mutate.sh"; exit 2; fi
file=$(printf '%s' "$row" | cut -d'|' -f2)
expr=$(printf '%s' "$row" | cut -d'|' -f3)
filter=$(printf '%s' "$row" | cut -d'|' -f4)
if [[ ! -f "$file" ]]; then echo "mutate: $id names $file, which does not exist yet"; exit 2; fi

backup=$(mktemp)
cp "$file" "$backup"
# Restore the source AND rebuild: `swift test` rebuilt every target with the break in it, and
# a restored tree over a mutated .build/ is how a vendor-only binary once ran as "F1 evidence".
restore() { cp "$backup" "$file"; rm -f "$backup"; swift build >/dev/null 2>&1; }
trap restore EXIT INT TERM

sed -i '' -E "$expr" "$file"
if cmp -s "$backup" "$file"; then
  echo "mutate: $id did not change $file — the sed expression no longer matches the code"
  exit 2
fi
echo "mutate: applied $id to $file; running $filter"
out=$(swift test --filter "$filter" 2>&1); rc=$?
summary=$(printf '%s\n' "$out" | grep -aE "Executed [0-9]+ tests?" | tail -1)
if [[ -z "$summary" ]]; then
  if printf '%s\n' "$out" | grep -aq "error:"; then
    echo "mutate: $id did not compile — a mutation must leave the code buildable: $(printf '%s\n' "$out" | grep -a "error:" | head -1)"
  else
    echo "mutate: $id ran no test — the filter '$filter' matched nothing (renamed test?)"
  fi
  exit 2
fi
if [[ $rc -ne 0 ]]; then
  echo "mutate: $id CAUGHT — ${summary:-test run failed}"
  exit 0
else
  echo "mutate: $id ESCAPED — the named test stayed green: ${summary:-no summary}"
  exit 1
fi
