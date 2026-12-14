# Sawatch 50/50 Feedback Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Fix the Live Entry, Live Reads, roster and navigation bugs reported by Sawatch 50/50 volunteers, and add the small UX improvements from the same feedback (GitHub issues #13, #14, #15, #16, #19, #20, #21, #22, #25, #26).

**Architecture:** First extract the event-details parsing that is duplicated today in event selection and Refresh Roster into one `EventDetails.apply`. That gives a single place to persist the event's home time zone (#13), re-resolve names (#20) and drive the not-found hint (#19). Then fix the Live Entry layout so it fits a phone. Every later Live Entry change (#21, #22) builds on that fixed layout. Navigation fixes (#14, #26) share one new `reloadForCurrentStation()` on the tracker.

**Tech Stack:** Swift + some Obj-C, UIKit (programmatic), Core Data, XCTest. No third-party dependencies.

**Spec:** GitHub issues #13–#16, #19–#22, #25, #26 on SplitTime/ost-remote (`gh issue view <n>`). Out of scope / deferred: #17, #18, #23, #24.

## Decisions already made (with the user, 2026-12-13)

- **#25** means *which race each runner is in* (e.g. `50K` / `50M`) on Cross Check rows, using the cached `CurrentCourse.eventShortNames`. It does **not** mean split mileage.
- **#26** Change Event is **blocked** while the current event has unsynced entries. The alert offers **Sync Now** and **Cancel** only, with no "switch anyway" option.

## Root causes found while planning (verify, don't re-derive)

- **#13:** `LiveReadsFormat.clock` prefers `enteredTime`. RFID (`ost-timing-system`) reads carry an `enteredTime` that isn't in event-local time. The only caller (`OSTLiveReadsViewController.swift:127`) never passes a zone, so the fallback uses the device zone. The event group's `homeTimeZone` (a Rails name, e.g. `"Mountain Time (US & Canada)"`) is in the event-details payload but is never stored.
- **#14:** When Live Entry is already the drawer's center, `showTracker()` is a no-op re-assignment (`OSTDrawerContainer.centerViewController` guards `oldValue !== new`). The station picker is a page sheet, so dismissing it does **not** call the tracker's `viewWillAppear`. As a result the title and In/Out buttons keep the old station. It works "sometimes" because it does work when the center was another screen. Separately, `OSTEventSelectionViewController.onCancel` *toggles* the drawer, which re-opens the menu that `onChangeStation` just closed.
- **#15 / #16 (hypothesis, Task 5 confirms):** The Live Entry display zone needs about 534pt. On a 390×844 iPhone the body has about 679pt once the Auto Sync strip (28pt) appears. The number pad's 30% share (priority 999) gives way, and the remaining layout is over-constrained. `lblPersonAdded` has the lowest compression resistance, so it collapses first (#15, right after recording, when the strip turns "pending"). When the required constraints conflict, the pad's bottom can get pushed past the safe area (#16). Navigating away and back re-lays out the screen.

## Global Constraints

- **iOS floor 12.0.** No iOS 13+ APIs without `#available` guards. No SF Symbols.
- **Theme-only styling:** colors, fonts and metrics come from `Theme` (`OST Tracker/Swift/DesignSystem/`).
- **Module** `OST_Remote`; tests use `@testable import OST_Remote`.
- **Worktree:** all work in one worktree on branch `sawatch-feedback` (worktree `.claude/worktrees/sawatch-feedback`). Confirm `git branch --show-current` before every commit.
- **Register new files** with `ruby scripts/add_file_to_targets.rb "<path>" <targets>`: sources → `"OST Remote 2" "OST Remote Dev"`, tests → `"OST TrackerTests"`. Never hand-edit `project.pbxproj`.
- **Core Data model is frozen:** there is a single model version, so adding an attribute would break existing on-device stores. New persisted values go in `UserDefaults`.
- **Test command** (sim **iPhone 17 Pro**, scheme **OST Remote Dev**):
  ```bash
  xcodebuild test -project "OST Tracker.xcodeproj" -scheme "OST Remote Dev" \
    -destination 'platform=iOS Simulator,name=iPhone 17 Pro,OS=26.2' IPHONEOS_DEPLOYMENT_TARGET=15.0 \
    -only-testing:"OST TrackerTests/<TestClass>"
  ```
  `OS=26.2` and `IPHONEOS_DEPLOYMENT_TARGET=15.0` are required: Xcode 27 rejects a 12.0 target, and the iOS 27 runtime refuses to launch non-UIScene apps. This command-line override does **not** change the project file, so the iOS 12 floor still binds the code. Baseline: 200 tests, 1 skipped, 0 failures.
  Full suite: drop `-only-testing`. It must be green before each commit.
- **Core Data tests** use `CoreDataStack.shared = CoreDataStack(inMemory: true)` in `setUp` and restore the saved stack in `tearDown` (pattern: `AutoSyncControllerTests`).
- **Commit messages** reference the issue (`Fixes #13`) and end with the attribution trailer from the session.
- **Visual verification** of changed screens is handed to the user at the end (screenshots via the `run` skill if available). Don't block tasks on it.

## Review Focus

1. **Event with no `homeTimeZone` / unknown Rails zone name:** Live Reads must fall back to the device zone and never show `—` for a read that has an `absoluteTime`. (Task 2 test.)
2. **Roster refresh while a held entry for an unknown bib is on screen:** the held entry's name updates in place, and Auto Sync's hold isn't released by the refresh. (Task 3 test + Task 4 manual check.)
3. **Live Entry on a short phone (375×667) with the Auto Sync strip visible:** nothing collapses to zero height and all four number-pad rows stay inside the safe area. (Task 5 test.)
4. **Change Station while Live Entry is the current screen, then record:** the new entry carries the new station's `splitName`/`bitKey`. (Task 9 test on `reloadForCurrentStation`.)
5. **Change Event when the old and new groups share bib numbers:** after the switch, bib lookup resolves against the new roster only, and exactly one `CurrentCourse` row exists. (Task 10 test.)

---

### Task 1: Shared `EventDetails.apply` + home time zone store

**Files:**
- Create: `OST Tracker/Swift/EventDetails.swift`
- Modify: `OST Tracker/ViewControllers/OSTEventSelectionViewController.swift` (`onNext`, the block after `CurrentCourse.mr_createEntity()`)
- Modify: `OST Tracker/ViewControllers/OSTRightMenuViewController.swift` (`onRefreshRoster` success path)
- Test: `OST TrackerTests/Swift/EventDetailsTests.swift` (uses `Verification/fixtures/event_details_437.json` via `FixtureLoader`)

**Interfaces:**
- Produces:
  - `enum EventDetails { static func apply(_ root: [String: Any], to course: CurrentCourse) }`. Sets `dataEntryGroups`, `monitorPacers`, `eventIdsAndSplits`, `eventShortNames`, reconciles `EffortModel` from `included`, and stores `data.attributes.homeTimeZone` via `EventTimeZone.store`. It does **not** set event/split identity fields (callers own those) and does **not** save.
  - `enum EventTimeZone { static func store(railsName: String?); static func current() -> TimeZone; static func timeZone(forRailsName: String?) -> TimeZone? }`. UserDefaults key `"OSTEventHomeTimeZone"`. `current()` falls back to `.current`. The map must cover at least: Pacific, Mountain, Central, Eastern `(US & Canada)`, `Arizona`, `Alaska`, `Hawaii`, `Atlantic Time (Canada)`, `UTC`, `London`. Copying the full ActiveSupport `TimeZone::MAPPING` table is acceptable. Also accept a value that is already an IANA identifier.

- [ ] **Step 1: Write failing tests**
  - `test_apply_setsGroupsShortNamesAndPacers`: apply the fixture to a fresh `CurrentCourse`; assert `dataEntryGroups` count equals the fixture's, `eventShortNames`/`eventIdsAndSplits` keyed by event id `"471"`, `monitorPacers` matches the fixture.
  - `test_apply_reconcilesEfforts`: after apply, `EffortModel.mr_findFirst(with: bibNumber == 7)?.fullName == "Camellia Klein"` (confirm the bib/name against the fixture).
  - `test_apply_storesHomeTimeZone`: `EventTimeZone.current().identifier == "America/Denver"`.
  - `test_timeZone_unknownNameIsNil_andCurrentFallsBack`: `timeZone(forRailsName: "Narnia") == nil`; after `store(railsName: nil)`, `current() == .current`.
  - `test_timeZone_acceptsIANAIdentifier`: `timeZone(forRailsName: "America/Denver")?.identifier == "America/Denver"`.
- [ ] **Step 2: Run, expect compile failure** (`EventDetails` undefined).
- [ ] **Step 3: Implement** `EventDetails.swift`, then replace the duplicated parsing in both call sites with `EventDetails.apply(root, to: course)`. Keep each caller's own identity assignments and `mr_saveDefaultContext()`.
- [ ] **Step 4: Run `EventDetailsTests` plus the full suite; expect PASS.**
- [ ] **Step 5: Commit** `refactor: share event-details parsing; persist event home time zone (prep #13)`.

### Task 2: Live Reads in event-local time (#13)

**Files:**
- Modify: `OST Tracker/Swift/LiveReadsFormat.swift` (`clock`)
- Modify: `OST Tracker/ViewControllers/OSTLiveReadsViewController.swift:127` (pass `zone: EventTimeZone.current()`)
- Test: `OST TrackerTests/Swift/LiveReadsFormatTests.swift`

**Interfaces:**
- Consumes: `EventTimeZone.current()` (Task 1).
- Produces: `LiveReadsFormat.clock(enteredTime:absoluteTime:zone:)`, same signature with new precedence: **parseable `absoluteTime` in `zone` first**, `enteredTime`'s clock as fallback, otherwise `—`.

- [ ] **Step 1: Write failing tests**
  - `test_clock_prefersAbsoluteTimeInEventZone`: `clock(enteredTime: "15:42:03", absoluteTime: "2026-06-20T15:42:03.000Z", zone: TimeZone(identifier: "America/Denver")!) == "09:42:03"`.
  - `test_clock_rfidUTCEnteredTimeIsIgnoredWhenAbsolutePresent`: `enteredTime: "2026-06-20T15:42:03Z"`, same absolute and zone → `"09:42:03"`.
  - `test_clock_unparseableAbsoluteFallsBackToEnteredTime`: `absoluteTime: "garbage"`, `enteredTime: "10:42:03"` → `"10:42:03"`.
  - The existing `keepsBareEnteredTime` / `extractsTimeFromFullEnteredTimestamp` tests (absolute `nil`) must still pass unchanged.
- [ ] **Step 2: Run; expect the two precedence tests to FAIL.**
- [ ] **Step 3: Swap the precedence in `clock`, update its doc comment, and pass the zone at the call site.**
- [ ] **Step 4: Run `LiveReadsFormatTests`; expect PASS.**
- [ ] **Step 5: Commit** `fix: show live reads in the event's local time (Fixes #13)`.

### Task 3: `RosterRefresher` service + re-resolve "Bib not found" entries (#20)

**Files:**
- Create: `OST Tracker/Swift/RosterRefresher.swift`
- Modify: `OST Tracker/ViewControllers/OSTRightMenuViewController.swift` (`onRefreshRoster` becomes a thin caller: spinner, alert on error, toast on success)
- Modify: `OST Tracker/ViewControllers/OSTRunnerTrackerViewController.swift` (observe `RosterRefresher.didRefreshNotification`; if `lastEntry` is held and now has a name, update `lblPersonAdded` and the badge **without** releasing the hold)
- Test: `OST TrackerTests/Swift/RosterRefresherTests.swift`

**Interfaces:**
- Consumes: `EventDetails.apply` (Task 1).
- Produces:
  - `enum EntryNameResolver { @discardableResult static func fillMissingNames() -> Int }`. For every `EntryModel` with `submitted == nil` and an empty/nil `fullName`, it looks up `EffortModel` by `bibNumber` (as `NSDecimalNumber`), sets `fullName`, sets `entryCourseId = effort.eventId?.stringValue` if nil, and returns the count fixed. It does not save.
  - `final class RosterRefresher { static let shared; static let didRefreshNotification: Notification.Name; private(set) var isRefreshing: Bool; func refresh(completion: @escaping (Error?) -> Void) }`. Injectable fetch: `init(fetch: @escaping (String, @escaping (Any?, Error?) -> Void) -> Void = OSTBackend.shared.getEventsDetails)`. On success it calls `EventDetails.apply`, then `EntryNameResolver.fillMissingNames()`, then `mr_saveDefaultContext()`, then posts the notification, then calls completion. A second call while one is in flight completes with no work.

- [ ] **Step 1: Write failing tests** (in-memory store)
  - `test_fillMissingNames_fillsUnsubmittedUnknownBib`: an entry with bib `"7"` and `fullName = nil`, plus an effort with bib 7 named "Camellia Klein" → returns 1, entry `fullName == "Camellia Klein"`, `entryCourseId` set.
  - `test_fillMissingNames_skipsSubmittedAndNamedEntries`: a submitted unnamed entry and an unsubmitted entry already named "X" → returns 0, both unchanged.
  - `test_refresh_appliesDetailsResolvesNamesAndNotifies`: stub fetch returns the fixture; an unnamed entry for a fixture bib exists beforehand → completion error is nil, the entry is named, and `didRefreshNotification` was posted.
  - `test_refresh_propagatesFetchError`: stub fetch returns an `NSError` → completion receives it and entries are unchanged.
- [ ] **Step 2: Run; expect compile failure.**
- [ ] **Step 3: Implement, rewire the menu, add the tracker observer** (register in `viewWillAppear`, remove in `viewWillDisappear`).
- [ ] **Step 4: Run `RosterRefresherTests` plus the full suite; expect PASS.**
- [ ] **Step 5: Commit** `feat: re-resolve unknown bibs after Refresh Roster (Fixes #20)`.

### Task 4: Refresh Roster hint on "Bib not found" (#19)

**Files:**
- Modify: `OST Tracker/ViewControllers/OSTRunnerTrackerViewController.swift`
- Test: `OST TrackerTests/Swift/BibNotFoundHintTests.swift`

**Interfaces:**
- Consumes: `RosterRefresher.shared.refresh(completion:)` (Task 3).
- Produces: `enum BibNotFoundHint { static let message = "Not on this roster. Try Refresh Roster."; static let actionTitle = "Refresh Roster" }`. Define it at file scope in the tracker file (like `EntryButtonLayout`).

Behavior: in `updateBibInfo()`'s not-found branch, set `lblSecondaryInfo.text = BibNotFoundHint.message` and show a secondary (bordered, tint text, height ≥ 44) `btnRefreshRoster` in the result slot. Do the same after recording an unknown bib (the "Bib not found" branch of `onEntryButton`). Tapping it disables the button and calls `RosterRefresher.shared.refresh`. On completion: re-enable the button, show the error as an `OSTToast` on failure, and on success call `updateBibInfo()` if the bib field is unchanged. Hide the button in every other branch and in `cleanData()`.

- [ ] **Step 1: Write failing test** `test_hintCopy` asserting both strings exactly as written above.
- [ ] **Step 2: Run; expect FAIL.**
- [ ] **Step 3: Implement.**
- [ ] **Step 4: Run the full suite; expect PASS. Manually: type an unknown bib in the sim, see the hint and button, tap it, and the toast appears.**
- [ ] **Step 5: Commit** `feat: point volunteers to Refresh Roster on unknown bibs (Fixes #19)`.

### Task 5: Live Entry fits a phone: name visible, number pad intact (#15, #16)

**REQUIRED SUB-SKILL:** superpowers:systematic-debugging. Confirm the over-constraint hypothesis before changing layout.

**Files:**
- Modify: `OST Tracker/ViewControllers/OSTRunnerTrackerViewController.swift` (`applyAdaptiveSizing`, `makeDisplayZone`, `makeResultSlot`, `makeToggleRow`, `makeEntryRow`)
- Modify: `OST Tracker/Swift/NumberPadView.swift` (add `var keyButtons: [UIButton]` for tests)
- Test: `OST TrackerTests/Swift/RunnerTrackerLayoutTests.swift`

**Interfaces:**
- Produces (test seams; widen access from `private` to `internal`, no behavior change): `lblPersonAdded`, `numberPad`, `runnerBadge`, `renderStatus(_:)` on the tracker; `NumberPadView.keyButtons`.

- [ ] **Step 1: Reproduce.** Run the app on iPhone 17 Pro with Auto Sync on and record a bib. Capture the console's "Unable to simultaneously satisfy constraints" output and a screenshot. Note which constraint is broken.
- [ ] **Step 2: Write failing layout tests.** Helper: host the tracker in a `UIWindow` with the given frame, set `additionalSafeAreaInsets`, call `renderStatus(AutoSyncStatus(state: .pending, pendingCount: 1, lastSyncDate: nil))`, set `lblPersonAdded.text = "Camellia Klein"`, show `runnerBadge`, then `view.layoutIfNeeded()`.
  - `test_phone390x844_nameNotCompressed`: `lblPersonAdded.bounds.height >= lblPersonAdded.intrinsicContentSize.height - 0.5` (insets top 47, bottom 34).
  - `test_phone390x844_padInsideSafeArea_keysAtLeast44`: the pad's frame (converted to `view`) has `maxY <= view.safeAreaLayoutGuide.layoutFrame.maxY + 0.5`, and every `keyButtons[i].bounds.height >= 44`.
  - `test_phone375x667_nothingCollapses`: same name assertion; pad inside safe area; keys `>= 28` (insets top 20, bottom 0).
  - `test_pad1024x1366_unchanged`: name not compressed; keys `>= 44`.
- [ ] **Step 3: Run; expect the 390×844 and 375×667 tests to FAIL** (this confirms the hypothesis; if they pass, stop and report the Step 1 findings instead).
- [ ] **Step 4: Fix.** Give `lblPersonAdded` required vertical compression resistance. Apply a compact-height variant when `view.bounds.height < 900` and the idiom is phone. Use these levers in this order until the tests pass: result slot 120→104; entry buttons `buttonHeight + 16`→`buttonHeight`; toggles 46→40; custom spacings 14/16→8; bib font 64→52; hide `lblTimeOfTheDay`. The constraint is that the pad keeps its 4 rows inside the safe area. If the 375×667 case can't be met with these levers, stop and report the measured heights rather than inventing a new layout.
- [ ] **Step 5: Run the layout tests plus the full suite; expect PASS. Re-run Step 1's repro: no constraint-break log.**
- [ ] **Step 6: Commit** `fix: fit Live Entry on phones so the runner name and number pad stay visible (Fixes #15, Fixes #16)`.

### Task 6: Distinct Edit and full-width Confirm on the held entry (#22)

**Files:**
- Modify: `OST Tracker/Runner badge/OSTRunnerBadge.swift`
- Modify: `OST Tracker/ViewControllers/OSTRunnerTrackerViewController.swift` (wire `editButton` to `onRunnerInfo`; remove the badge-wide tap gesture; toggle `editButton` everywhere `confirmButton` is toggled)
- Test: `OST TrackerTests/Swift/RunnerBadgeTests.swift`

**Interfaces:**
- Consumes: the result-slot heights from Task 5 (the badge must lay out at both 120 and 104).
- Produces: `OSTRunnerBadge.confirmButton: PrimaryButton` (role `.success`, title `"Confirm"`) and `OSTRunnerBadge.editButton: UIButton` (title `"Edit"`, bordered secondary style: tint title, `Theme.separator` 1pt border, clear fill). They sit in a bottom row inside the badge: Edit leading at about 30% width, Confirm filling the rest. Both are ≥ 44pt tall. The pencil glyph is removed (the Edit button replaces it). Keep the `@objc` API (`init(frame:)`, `update(with:)`, `adjustFontSizes()`).

- [ ] **Step 1: Write failing tests.** Lay the badge out at 343×104 and at 343×120:
  - `test_confirmIsPrimaryButton_titledConfirm`
  - `test_buttonsAtLeast44Tall`
  - `test_confirmWiderThanEditAndAtLeastHalfWidth`: `confirm.width >= 0.5 * badge.width && confirm.width > edit.width`
  - `test_editTitleAndAccessibility`: title `"Edit"`, accessibilityLabel `"Edit recorded time"`
- [ ] **Step 2: Run; expect FAIL.**
- [ ] **Step 3: Implement.** Re-run Task 5's `RunnerTrackerLayoutTests`; they must stay green.
- [ ] **Step 4: Run the full suite; expect PASS.**
- [ ] **Step 5: Commit** `feat: separate Edit and full-width Confirm for held entries (Fixes #22)`.

### Task 7: Auto Sync toggle on Live Entry (#21)

**Files:**
- Modify: `OST Tracker/ViewControllers/OSTRunnerTrackerViewController.swift` (`makeHeader`, `onStatusChanged`)
- Modify: `OST Tracker/ViewControllers/OSTRightMenuViewController.swift` (observe `statusChangedNotification`; set `autoSyncSwitch.isOn` from `autoSyncEnabled`)
- Test: `OST TrackerTests/Swift/RunnerTrackerLayoutTests.swift` (add cases)

**Interfaces:**
- Consumes: `AutoSyncController.shared.autoSyncEnabled` (get/set) and `statusChangedNotification` (already posted on toggle; see `AutoSyncControllerTests.test_togglingEnabled_postsStatusChanged`).
- Produces: `autoSyncSwitch: UISwitch` on the tracker header, preceded by an `"Auto Sync"` caption label, placed between the title and the menu button. `accessibilityLabel = "Auto Sync"`.

- [ ] **Step 1: Write failing tests** (in-memory store, restore `autoSyncEnabled = false` in tearDown):
  - `test_headerSwitchReflectsController`: set `autoSyncEnabled = true`, call `viewWillAppear` → `autoSyncSwitch.isOn`.
  - `test_headerSwitchWritesController`: set the switch off and send `.valueChanged` → `autoSyncEnabled == false`.
  - `test_headerSwitchFollowsExternalChange`: the tracker is visible; set `autoSyncEnabled = true` elsewhere; after the notification, `autoSyncSwitch.isOn`.
  - `test_header390_titleNotTruncatedToZero`: at 390pt width with a long station name, the title's width is > 0 and the switch is fully inside the header.
- [ ] **Step 2: Run; expect FAIL.**
- [ ] **Step 3: Implement** (both the tracker and the menu re-read `autoSyncEnabled` in their status-changed handlers).
- [ ] **Step 4: Run the full suite; expect PASS.**
- [ ] **Step 5: Commit** `feat: Auto Sync toggle on the Live Entry screen (Fixes #21)`.

### Task 8: Race chip per runner in Cross Check (#25)

**Files:**
- Modify: `OST Tracker/Swift/CrossCheck/CrossCheckPresentation.swift`
- Modify: `OST Tracker/Swift/CrossCheck/CrossCheckListViews.swift` (`CrossCheckExpectedCell`, plus any other cell that renders a `CrossCheckRow`)
- Modify: `OST Tracker/ViewControllers/OSTCrossCheckViewController.swift` (`facts(for:)`)
- Test: `OST TrackerTests/Swift/CrossCheckPresentationTests.swift`, `OST TrackerTests/Swift/CrossCheckListViewsTests.swift`

**Interfaces:**
- Produces: `EffortFacts.raceName: String?` and `CrossCheckRow.raceName: String?`, copied through by `build(from:)`. Add `static func raceName(eventId: String?, shortNames: [String: String]) -> String?`, which returns the short name **only when `shortNames.count > 1`** (no chip for single-race groups) and nil for blank names. The cells show a small chip (Theme caption font, `Theme.secondaryLabel` border) after the name, hidden when `raceName == nil`.

- [ ] **Step 1: Write failing tests**
  - `test_raceName_multiEventGroupReturnsShortName`: `raceName(eventId: "1", shortNames: ["1": "50K", "2": "50M"]) == "50K"`
  - `test_raceName_singleEventGroupIsNil`: `["1": "50K"]` → nil
  - `test_raceName_blankOrUnknownIsNil`
  - `test_build_carriesRaceName`
  - `testExpectedCellShowsRaceChip` / `testExpectedCellHidesChipWhenNil` (add `var raceText: String?` and `var isRaceChipHidden: Bool` accessors, matching the existing `bibText`/`nameText`).
- [ ] **Step 2: Run; expect FAIL.**
- [ ] **Step 3: Implement**; in the VC, pass `effort.eventId?.stringValue` and `CurrentCourse.eventShortNames`.
- [ ] **Step 4: Run the full suite; expect PASS.**
- [ ] **Step 5: Commit** `feat: show each runner's race in Cross Check (Fixes #25)`.

### Task 9: Reliable Change Station (#14)

**Files:**
- Modify: `OST Tracker/ViewControllers/OSTRunnerTrackerViewController.swift`
- Modify: `OST Tracker/ViewControllers/OSTEventSelectionViewController.swift` (`onNext` changeStation branch, `onCancel`)
- Modify: `OST Tracker/ViewControllers/OSTRightMenuViewController.swift` (`onChangeStation`: `closeDrawer()` then present, not toggle)
- Test: `OST TrackerTests/Swift/StationSwitchTests.swift`

**Interfaces:**
- Produces: `@objc func reloadForCurrentStation()` on `OSTRunnerTrackerViewController`. It sets the title from `CurrentCourse.splitName`, then runs `configureEntryButtons()`, `configurePacerToggle()` and `cleanData()`. `viewWillAppear` calls it in place of those inline lines. The event-selection changeStation branch calls `AppDelegate.getInstance()?.showTracker()` and then `(AppDelegate.getInstance()?.rightMenuVC.centerViewController as? OSTRunnerTrackerViewController)?.reloadForCurrentStation()` (`OSTTrackerVC` is private to AppDelegate.m) before dismissing. `onCancel` calls `closeDrawer()`, **not** toggle.

- [ ] **Step 1: Write failing tests** (in-memory store, `CurrentCourse` built from the fixture's `dataEntryGroups`):
  - `test_reloadForCurrentStation_updatesTitleAndButtons`: load the tracker at station A; change `CurrentCourse.splitName`/`splitAttributes` to "Raspberry 1" (In + Out); call `reloadForCurrentStation()` → the title is "Raspberry 1", and the left/right buttons show "Raspberry 1 In" / "Raspberry 1 Out" and are both visible. Expose `lblTitle`, `btnLeft` and `btnRight` as internal.
  - `test_reloadForCurrentStation_releasesHeldEntry`: after reload, `cleanData()` has run (badge hidden).
- [ ] **Step 2: Run; expect FAIL.**
- [ ] **Step 3: Implement.**
- [ ] **Step 4: Run the full suite; expect PASS. Manually: with Live Entry showing, Menu → Change Station → choose another station. The title and buttons update; Cancel leaves the drawer closed.**
- [ ] **Step 5: Commit** `fix: Change Station always updates Live Entry (Fixes #14)`.

### Task 10: Change Event without logging out (#26)

**Files:**
- Modify: `OST Tracker/ViewControllers/OSTRightMenuViewController.swift` (new `changeEventRow = MenuRow(title: "Change Event")` above Change Station)
- Modify: `OST Tracker/ViewControllers/OSTEventSelectionViewController.swift` (new `changeEvent` mode)
- Modify: `OST Tracker/Swift/AutoSync/AutoSyncController.swift` (expose the count)
- Test: `OST TrackerTests/Swift/ChangeEventTests.swift`

**Interfaces:**
- Consumes: `EventDetails.apply` (Task 1), `reloadForCurrentStation()` (Task 9).
- Produces:
  - `@objc var unsyncedEntryCount: Int` on `AutoSyncController`: `fetchPending().count` (holds ignored).
  - `enum ChangeEventGate { case proceed, mustSync(count: Int); static func evaluate(unsynced: Int) -> ChangeEventGate }`.
  - `@objc var changeEvent = false` on `OSTEventSelectionViewController`. In this mode it loads events like the login flow (`loadEvents()`), shows **Cancel** (not Log Out), and in `onNext` **replaces** the course: truncate `CurrentCourse` and `CourseSplits`, create one new `CurrentCourse`, set the identity fields exactly like the login path, call `EventDetails.apply`, save, then `showTracker()`, `reloadForCurrentStation()` and dismiss. It must not call `loadLeftMenu()`.
  - Menu tap: if `evaluate(unsynced:)` is `.mustSync(n)`, show the alert titled `"Sync before changing events"`, message `"\(n) entries haven't synced yet."`, actions `"Sync Now"` (calls `AutoSyncController.shared.syncNow()`) and `"Cancel"`. If `.proceed`, close the drawer and present the picker full screen with `changeEvent = true`.

- [ ] **Step 1: Write failing tests**
  - `test_gate_blocksWhenUnsynced`: `evaluate(unsynced: 3) == .mustSync(count: 3)`; `evaluate(unsynced: 0) == .proceed`.
  - `test_unsyncedEntryCount_countsCurrentEventOnly`: two unsubmitted entries for the current `eventId`, one for another, one submitted → 2.
  - `test_replaceCourse_leavesExactlyOneCurrentCourse`: start with a course for group A; run the change-event apply path (factor it as `static func replaceCurrentCourse(event: EventModel, station: [String: Any], details: [String: Any])` on the VC) for the fixture group → `CurrentCourse.mr_findAll().count == 1`, its `eventId` is the new group, and the roster contains only fixture efforts.
- [ ] **Step 2: Run; expect FAIL.**
- [ ] **Step 3: Implement.**
- [ ] **Step 4: Run the full suite; expect PASS. Manually: with an unsynced entry, Change Event shows the sync alert. After syncing, pick another event and station; Live Entry shows the new station, and an old-roster bib now reads "Bib Not Found".**
- [ ] **Step 5: Commit** `feat: change event group without logging out (Fixes #26)`.

---

## Finish

- [ ] Full suite green on iPhone 17 Pro.
- [ ] Whole-branch review (superpowers:requesting-code-review) against this plan and the issues.
- [ ] Hand the user a visual-check list: Live Entry (idle, recorded, unknown bib with hint, Auto Sync on/off) on iPhone 17 Pro and iPhone SE (3rd gen); Live Reads with an RFID read; Cross Check in a multi-race group; Change Station; Change Event.
- [ ] superpowers:finishing-a-development-branch (PR body lists each `Fixes #n`).
