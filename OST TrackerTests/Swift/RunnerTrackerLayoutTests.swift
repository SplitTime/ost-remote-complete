import XCTest
@testable import OST_Remote

/// Live Entry must fit a phone with the Auto Sync strip showing: the runner name
/// keeps its full height (#15) and the number pad keeps all four rows inside the
/// safe area (#16).
final class RunnerTrackerLayoutTests: XCTestCase {
    private var savedStack: CoreDataStack!
    private var window: UIWindow?
    private var savedAutoSync = false

    override func setUp() {
        super.setUp()
        // viewWillAppear reads CurrentCourse; keep it off the on-disk store.
        savedStack = CoreDataStack.shared
        savedAutoSync = AutoSyncController.shared.autoSyncEnabled
        CoreDataStack.shared = CoreDataStack(inMemory: true)
    }

    override func tearDown() {
        window?.isHidden = true
        window = nil
        AutoSyncController.shared.autoSyncEnabled = false
        CoreDataStack.shared = savedStack
        savedStack = nil
        super.tearDown()
    }

    // MARK: - Helper

    /// Hosts the tracker in a window of the given size and simulates the device's
    /// safe-area insets with `additionalSafeAreaInsets`. The test host is an
    /// iPhone 17 Pro simulator, and its own device insets leak into a test window
    /// (measured: +62 top, plus whatever of the 34pt home-indicator inset the
    /// window overlaps), so the window's leaked insets are measured first and
    /// cancelled out, leaving exactly `insets`. `idiom` overrides the trait idiom.
    private func makeTracker(size: CGSize, insets: UIEdgeInsets,
                             idiom: UIUserInterfaceIdiom = .phone,
                             file: StaticString = #filePath, line: UInt = #line) -> OSTRunnerTrackerViewController {
        let container = UIViewController()
        let tracker = OSTRunnerTrackerViewController()
        container.addChild(tracker)
        container.view.addSubview(tracker.view)
        tracker.view.frame = container.view.bounds
        tracker.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        tracker.didMove(toParent: container)
        container.setOverrideTraitCollection(UITraitCollection(userInterfaceIdiom: idiom), forChild: tracker)

        let w = UIWindow(frame: CGRect(origin: .zero, size: size))
        w.rootViewController = container
        w.isHidden = false
        window = w
        w.layoutIfNeeded()
        let leaked = container.view.safeAreaInsets
        container.additionalSafeAreaInsets = UIEdgeInsets(top: insets.top - leaked.top,
                                                          left: insets.left - leaked.left,
                                                          bottom: insets.bottom - leaked.bottom,
                                                          right: insets.right - leaked.right)

        tracker.renderStatus(AutoSyncStatus(state: .pending, pendingCount: 1, lastSyncDate: nil))
        tracker.lblPersonAdded.text = "Camellia Klein"
        tracker.runnerBadge.isHidden = false
        container.view.layoutIfNeeded()
        tracker.view.layoutIfNeeded()

        XCTAssertEqual(tracker.view.safeAreaInsets, insets,
                       "safe area must be exactly the simulated insets", file: file, line: line)
        logMeasurements(tracker, label: "\(Int(size.width))x\(Int(size.height))")
        return tracker
    }

    private func logMeasurements(_ t: OSTRunnerTrackerViewController, label: String) {
        guard ProcessInfo.processInfo.environment["OST_LAYOUT_DEBUG"] != nil else { return }
        let zone = (t.numberPad.superview?.superview as? UIStackView)?.arrangedSubviews.first
        let keys = t.numberPad.keyButtons.map { $0.bounds.height }
        print("LAYOUT[\(label)] safe=\(t.view.safeAreaLayoutGuide.layoutFrame.height) "
              + "zone=\(zone?.bounds.height ?? -1) pad=\(t.numberPad.bounds.height) "
              + "padMaxY=\(t.numberPad.convert(t.numberPad.bounds, to: t.view).maxY) "
              + "safeMaxY=\(t.view.safeAreaLayoutGuide.layoutFrame.maxY) "
              + "keyMin=\(keys.min() ?? -1) name=\(t.lblPersonAdded.bounds.height) "
              + "nameIntrinsic=\(t.lblPersonAdded.intrinsicContentSize.height)")
    }

    private func assertNameNotCompressed(_ t: OSTRunnerTrackerViewController,
                                         file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertGreaterThanOrEqual(t.lblPersonAdded.bounds.height,
                                    t.lblPersonAdded.intrinsicContentSize.height - 0.5,
                                    "runner name is compressed", file: file, line: line)
    }

    /// Every visible row of the display stack keeps its full height: labels and the
    /// bib field their intrinsic height, the fixed-height rows (result slot, toggle
    /// row, entry row) their height constant (their compressed fitting size). The
    /// over-constrained zone otherwise crushes an arbitrary row.
    private func assertNoDisplayRowCompressed(_ t: OSTRunnerTrackerViewController,
                                              file: StaticString = #filePath, line: UInt = #line) {
        guard let displayStack = t.lblPersonAdded.superview as? UIStackView else {
            return XCTFail("runner name is not in the display stack", file: file, line: line)
        }
        for (i, row) in displayStack.arrangedSubviews.enumerated() where !row.isHidden {
            let required: CGFloat
            if row is UILabel || row is UITextField {
                required = row.intrinsicContentSize.height - 0.5
            } else {
                required = row.systemLayoutSizeFitting(UIView.layoutFittingCompressedSize).height
            }
            XCTAssertGreaterThanOrEqual(row.bounds.height, required,
                                        "display row \(i) (\(type(of: row))) is compressed",
                                        file: file, line: line)
        }
    }

    private func assertPadInsideSafeArea(_ t: OSTRunnerTrackerViewController,
                                         file: StaticString = #filePath, line: UInt = #line) {
        let padFrame = t.numberPad.convert(t.numberPad.bounds, to: t.view)
        XCTAssertLessThanOrEqual(padFrame.maxY, t.view.safeAreaLayoutGuide.layoutFrame.maxY + 0.5,
                                 "number pad extends below the safe area", file: file, line: line)
    }

    private func assertKeys(_ t: OSTRunnerTrackerViewController, atLeast minHeight: CGFloat,
                            file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(t.numberPad.keyButtons.count, 11, file: file, line: line)
        for (i, key) in t.numberPad.keyButtons.enumerated() {
            XCTAssertGreaterThanOrEqual(key.bounds.height, minHeight,
                                        "key \(i) is too short", file: file, line: line)
        }
    }

    private let insets390 = UIEdgeInsets(top: 47, left: 0, bottom: 34, right: 0)
    private let insets393 = UIEdgeInsets(top: 59, left: 0, bottom: 34, right: 0)
    private let insets375 = UIEdgeInsets(top: 20, left: 0, bottom: 0, right: 0)

    // MARK: - Tests

    func test_phone390x844_nameNotCompressed() {
        let t = makeTracker(size: CGSize(width: 390, height: 844), insets: insets390)
        assertNameNotCompressed(t)
        assertNoDisplayRowCompressed(t)
    }

    func test_phone390x844_padInsideSafeArea_keysAtLeast44() {
        let t = makeTracker(size: CGSize(width: 390, height: 844), insets: insets390)
        assertPadInsideSafeArea(t)
        assertKeys(t, atLeast: 44)
    }

    func test_phone393x852_nothingCompressed_keysAtLeast44() {
        let t = makeTracker(size: CGSize(width: 393, height: 852), insets: insets393)
        assertNameNotCompressed(t)
        assertNoDisplayRowCompressed(t)
        assertPadInsideSafeArea(t)
        assertKeys(t, atLeast: 44)
    }

    func test_phone375x667_nothingCollapses() {
        let t = makeTracker(size: CGSize(width: 375, height: 667), insets: insets375)
        assertNameNotCompressed(t)
        assertNoDisplayRowCompressed(t)
        assertPadInsideSafeArea(t)
        assertKeys(t, atLeast: 28)
    }

    /// The Refresh Roster button (unknown bib) must fit inside the result slot,
    /// at full 44pt touch height, on the smallest phone.
    func test_phone375x667_refreshRosterFitsResultSlot() {
        let t = makeTracker(size: CGSize(width: 375, height: 667), insets: insets375)
        t.txtBibNumber.text = "99999" // not on the (empty, in-memory) roster
        t.view.layoutIfNeeded()

        XCTAssertFalse(t.btnRefreshRoster.isHidden)
        XCTAssertGreaterThanOrEqual(t.btnRefreshRoster.bounds.height, 44)
        guard let secondary = t.btnRefreshRoster.superview, let slot = secondary.superview else {
            return XCTFail("refresh button is not in the result slot")
        }
        XCTAssertGreaterThanOrEqual(secondary.frame.minY, -0.5, "secondary lines overflow the slot top")
        XCTAssertLessThanOrEqual(secondary.frame.maxY, slot.bounds.height + 0.5,
                                 "secondary lines overflow the slot bottom")
        assertNoDisplayRowCompressed(t)
    }

    func test_pad1024x1366_unchanged() {
        let t = makeTracker(size: CGSize(width: 1024, height: 1366),
                            insets: UIEdgeInsets(top: 24, left: 0, bottom: 20, right: 0),
                            idiom: .pad)
        assertNameNotCompressed(t)
        assertKeys(t, atLeast: 44)
    }

    // MARK: - Auto Sync toggle (#21)

    func test_headerSwitchReflectsController() {
        let t = makeTracker(size: CGSize(width: 390, height: 844), insets: insets390)
        AutoSyncController.shared.autoSyncEnabled = true
        t.viewWillAppear(false)
        XCTAssertTrue(t.autoSyncSwitch.isOn)
        XCTAssertEqual(t.autoSyncSwitch.accessibilityLabel, "Auto Sync")
    }

    func test_headerSwitchWritesController() {
        let t = makeTracker(size: CGSize(width: 390, height: 844), insets: insets390)
        AutoSyncController.shared.autoSyncEnabled = true
        t.autoSyncSwitch.isOn = false
        t.autoSyncSwitch.sendActions(for: .valueChanged)
        XCTAssertFalse(AutoSyncController.shared.autoSyncEnabled)
    }

    func test_headerSwitchFollowsExternalChange() {
        let t = makeTracker(size: CGSize(width: 390, height: 844), insets: insets390)
        AutoSyncController.shared.autoSyncEnabled = false
        t.viewWillAppear(false)
        XCTAssertFalse(t.autoSyncSwitch.isOn)
        AutoSyncController.shared.autoSyncEnabled = true
        XCTAssertTrue(t.autoSyncSwitch.isOn)
        t.viewWillDisappear(false)
    }

    func test_header390_titleNotTruncatedToZero() {
        let t = makeTracker(size: CGSize(width: 390, height: 844), insets: insets390)
        t.lblTitle.text = "Sawatch Backcountry 100 - Hagerman Pass Aid Station"
        t.view.layoutIfNeeded()
        XCTAssertGreaterThan(t.lblTitle.bounds.width, 0)
        guard let header = t.autoSyncSwitch.superview?.superview else { return XCTFail("no header") }
        let sw = t.autoSyncSwitch.convert(t.autoSyncSwitch.bounds, to: header)
        XCTAssertGreaterThanOrEqual(sw.minX, 0)
        XCTAssertLessThanOrEqual(sw.maxX, header.bounds.width)
        guard let mb = t.menuButton else { return XCTFail("no menu button") }
        let menu = mb.convert(mb.bounds, to: header)
        XCTAssertLessThanOrEqual(sw.maxX, menu.minX + 0.5, "switch overlaps menu button")
    }
}
