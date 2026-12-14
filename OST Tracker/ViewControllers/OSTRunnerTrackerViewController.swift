//
//  OSTRunnerTrackerViewController.swift
//  OST Tracker
//
//  The app's core bib-entry screen, rebuilt in the new design language. The view
//  hierarchy is now a single adaptive Auto Layout tree (root vertical UIStackView
//  pinned to the safe-area guide) built entirely in code — no XIB, no frame-math.
//  Styling is sourced from `Theme` (colors + Font roles); the entry/toggle buttons
//  mirror `PrimaryButton`. The embedded `NumberPadView` and `OSTRunnerBadge` are
//  reused as-is.
//
//  Behavior is preserved verbatim from the prior implementation: the entry-button
//  permutations (1-in / 1-out / 1-in+1-out / 2-in / 2-out) with their
//  leftBitKey/rightBitKey semantics, the bib lookup, the record flow, and the
//  edit-sheet present flow.
//
//  The bib field is watched via KVO on `text` because NumberPadView mutates the
//  text programmatically (a target/action editingChanged event would not fire).
//

import UIKit
import CoreData

/// Copy for the hint shown when a typed bib is not on the roster.
enum BibNotFoundHint {
    static let message = "Not on this roster. Try Refresh Roster."
    static let actionTitle = "Refresh Roster"
}

/// The two record buttons derived from a split's data-entry sub-entries. Pure so
/// the permutation logic (1-in / 1-out / 1-in+1-out / 2-in / 2-out) is unit-tested
/// without the view controller.
struct EntryButtonLayout: Equatable {
    var leftTitle: String?
    var rightTitle: String?
    var leftHidden = false
    var rightHidden = false
    var leftBitKey: String?
    var rightBitKey: String?
}

/// Maps a split's `entries` (each with `subSplitKind` "in"/"out" and a `label`) to
/// the two record buttons, preserving the legacy permutations exactly.
func entryButtonLayout(for entries: [[String: Any]]) -> EntryButtonLayout {
    let ins = entries.filter { ($0["subSplitKind"] as? String) == "in" }
    let outs = entries.filter { ($0["subSplitKind"] as? String) == "out" }
    func label(_ e: [String: Any]) -> String? { e["label"] as? String }

    if ins.count == 1, outs.isEmpty {
        return EntryButtonLayout(leftTitle: label(ins[0]), rightHidden: true, leftBitKey: "in")
    }
    if ins.isEmpty, outs.count == 1 {
        return EntryButtonLayout(rightTitle: label(outs[0]), leftHidden: true, rightBitKey: "out")
    }
    if ins.count == 1, outs.count == 1 {
        return EntryButtonLayout(leftTitle: label(ins[0]), rightTitle: label(outs[0]),
                                 leftBitKey: "in", rightBitKey: "out")
    }
    if ins.count == 2 {
        return EntryButtonLayout(leftTitle: label(ins[0]), rightTitle: label(ins[1]),
                                 leftBitKey: "in", rightBitKey: "in")
    }
    if outs.count == 2 {
        return EntryButtonLayout(leftTitle: label(outs[0]), rightTitle: label(outs[1]),
                                 leftBitKey: "out", rightBitKey: "out")
    }
    return EntryButtonLayout() // degenerate config: both buttons visible, no keys
}

@objc(OSTRunnerTrackerViewController)
class OSTRunnerTrackerViewController: OSTBaseViewController, UITextFieldDelegate {

    // MARK: - Programmatic views (formerly XIB outlets)

    @objc let txtBibNumber = UITextField()
    let numberPad = NumberPadView()

    let lblTitle = UILabel()
    let autoSyncSwitch = UISwitch()
    private let lblTime = UILabel()
    private let lblTimeOfTheDay = UILabel()
    private let btnMenu = UIButton(type: .system)
    private let syncBadgeLabel = UILabel()

    let btnLeft = UIButton(type: .custom)
    let btnRight = UIButton(type: .custom)
    private let lblInTimeBadge = UILabel()
    private let lblOutTimeBadge = UILabel()

    private let btnStopped = UIButton(type: .custom)
    private let btnPacer = UIButton(type: .custom)

    let lblPersonAdded = UILabel()
    private let lblRunnerInfo = UILabel()
    private let lblSecondaryInfo = UILabel()
    private let lblAdded = UILabel()
    let btnRefreshRoster = UIButton(type: .system)
    let runnerBadge = OSTRunnerBadge(frame: CGRect(x: 0, y: 0, width: 320, height: 120))

    // Toggle row: a horizontal stack so the pacer toggle can be hidden cleanly.
    private let toggleRow = UIStackView()
    // Entry buttons live in a horizontal stack; permutations hide a button instead
    // of doing width math.
    private let entryRow = UIStackView()
    // Display zone + number-pad split. In landscape we flip this axis to side-by-side.
    private let bodyStack = UIStackView()

    private var entryButtonHeight: NSLayoutConstraint?
    // Rows the compact-height (phone) variant shrinks; see applyAdaptiveSizing.
    private let displayStack = UIStackView()
    private var resultSlotHeight: NSLayoutConstraint?
    private var toggleHeights: [NSLayoutConstraint] = []

    /// Live Entry heights. The regular values fit an iPad; a phone body (header +
    /// Auto Sync strip leave ~560–700pt) can't hold the regular display zone
    /// (~467pt) plus the number pad, so phones use the compact set.
    private enum Layout {
        static let resultSlotRegular: CGFloat = 120
        static let resultSlotCompact: CGFloat = 104
        static let toggleRegular: CGFloat = 46
        static let toggleCompact: CGFloat = 40
        static let bibSpacingRegular: CGFloat = 14
        static let toggleSpacingRegular: CGFloat = 16
        static let spacingCompact: CGFloat = 8
        static let bibFontCompact: CGFloat = 52
        static let compactMaxHeight: CGFloat = 900
    }

    // MARK: - State

    private var timer: Timer?
    private var racer: EffortModel?
    private var lastEntry: EntryModel?
    private var leftBitKey: String?
    private var rightBitKey: String?

    private static let didRegisterBibNotification = Notification.Name("OSTRunnerTrackerViewControllerDidRegisterBibNotification")

    // Hoisted so onTick (fires ~10×/s) doesn't allocate formatters each tick.
    private static let clockFormatter: DateFormatter = {
        let f = DateFormatter(); f.dateFormat = "HH:mm:ss"; return f
    }()
    // Weekday + 12-hour clock, matching the aid-station field view ("Fri 7:05AM").
    private static let dayClockFormatter: DateFormatter = {
        let f = DateFormatter(); f.dateFormat = "EEE h:mma"; return f
    }()

    // MARK: - Auto Sync status strip

    private let statusStrip: UILabel = {
        let l = UILabel()
        l.textAlignment = .center
        l.font = .systemFont(ofSize: 13, weight: .semibold)
        l.isUserInteractionEnabled = true
        l.isHidden = true
        l.translatesAutoresizingMaskIntoConstraints = false
        return l
    }()
    private var statusStripHeight: NSLayoutConstraint?
    private var didInsertStatusStrip = false

    private func color(for state: AutoSyncState) -> (UIColor, UIColor) {
        switch state {
        case .synced:  return (Theme.success, .white)
        case .pending: return (Theme.tint, .white)
        case .syncing: return (Theme.warning, .black)
        case .failed:  return (Theme.destructive, .white)
        case .offline: return (Theme.secondaryLabel, .white)
        case .disabled: return (.clear, .clear)
        }
    }

    func renderStatus(_ status: AutoSyncStatus) {
        installStatusStripIfNeeded()
        let visible = status.state != .disabled
        statusStrip.isHidden = !visible
        statusStripHeight?.constant = visible ? 28 : 0
        guard visible else { return }
        let (bg, fg) = color(for: status.state)
        statusStrip.backgroundColor = bg
        statusStrip.textColor = fg
        statusStrip.text = status.stripText
    }

    @objc private func onStatusChanged() {
        renderStatus(AutoSyncController.shared.currentStatus)
        autoSyncSwitch.isOn = AutoSyncController.shared.autoSyncEnabled
    }

    @objc private func onAutoSyncSwitch(_ sender: UISwitch) {
        AutoSyncController.shared.autoSyncEnabled = sender.isOn
    }

    @objc private func onStripTapped() {
        guard AutoSyncController.shared.currentStatus.isTappableForRetry else { return }
        AutoSyncController.shared.forceRetry()
    }

    /// The status strip sits just below the header bar and pushes the body down via
    /// its own height constraint (no frame shifting).
    private func installStatusStripIfNeeded() {
        guard !didInsertStatusStrip else { return }
        didInsertStatusStrip = true
        statusStrip.addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(onStripTapped)))
        rootStack.insertArrangedSubview(statusStrip, at: 1)
        let h = statusStrip.heightAnchor.constraint(equalToConstant: 0)
        h.isActive = true
        statusStripHeight = h
    }

    private let rootStack = UIStackView()

    // MARK: - Lifecycle

    override func loadView() {
        view = UIView()
        view.backgroundColor = Theme.background
        buildUI()
    }

    override func viewDidLoad() {
        super.viewDidLoad()

        numberPad.attach(to: txtBibNumber)

        txtBibNumber.addObserver(self, forKeyPath: "text", options: [.new, .old], context: nil)
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        NotificationCenter.default.addObserver(self, selector: #selector(onStatusChanged),
                                               name: AutoSyncController.statusChangedNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(onRosterRefreshed),
                                               name: RosterRefresher.didRefreshNotification, object: nil)
        renderStatus(AutoSyncController.shared.currentStatus)
        autoSyncSwitch.isOn = AutoSyncController.shared.autoSyncEnabled
        applyStationConfiguration()
        startClock()
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        NotificationCenter.default.removeObserver(self, name: AutoSyncController.statusChangedNotification, object: nil)
        NotificationCenter.default.removeObserver(self, name: RosterRefresher.didRefreshNotification, object: nil)
        // Leaving the screen commits the held entry so it never stays stuck unsynced.
        AutoSyncController.shared.releaseHeldEntry()
        timer?.invalidate()
        timer = nil
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        ostPositionBadgeAtMenu()
        refreshDynamicBorders()
        runnerBadge.adjustFontSizes()
    }

    /// Re-resolves layer border colors that were set from dynamic Theme colors as
    /// CGColors (which don't follow a light/dark switch). Without this the menu
    /// badge's ring stayed white in dark mode.
    private func refreshDynamicBorders() {
        guard #available(iOS 13.0, *) else { return }
        syncBadgeLabel.layer.borderColor = Theme.secondaryBackground.resolvedColor(with: traitCollection).cgColor
        let separator = Theme.separator.resolvedColor(with: traitCollection).cgColor
        btnStopped.layer.borderColor = separator
        btnPacer.layer.borderColor = separator
        btnRefreshRoster.layer.borderColor = separator
    }

    /// Positions the sync badge as a corner badge poking out beyond the menu
    /// button's top-right, so it overlaps only the icon's corner — never the
    /// "Menu" text. Overrides the base VC's inside-the-corner placement.
    override func ostPositionBadgeAtMenu() {
        guard let badgeSuper = syncBadgeLabel.superview, let menuSuper = btnMenu.superview else { return }
        let corner = menuSuper.convert(CGPoint(x: btnMenu.frame.maxX, y: btnMenu.frame.minY), to: badgeSuper)
        var f = syncBadgeLabel.frame
        f.origin.x = (corner.x - f.width * 0.6).rounded()
        f.origin.y = (corner.y - f.height * 0.35).rounded()
        syncBadgeLabel.frame = f
    }

    override func viewWillLayoutSubviews() {
        super.viewWillLayoutSubviews()
        applyAdaptiveSizing()
    }

    // MARK: - UI construction

    private func buildUI() {
        rootStack.axis = .vertical
        rootStack.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(rootStack)

        rootStack.addArrangedSubview(makeHeader())
        rootStack.addArrangedSubview(makeBody())

        let guide = view.safeAreaLayoutGuide
        NSLayoutConstraint.activate([
            rootStack.topAnchor.constraint(equalTo: guide.topAnchor),
            rootStack.leadingAnchor.constraint(equalTo: guide.leadingAnchor),
            rootStack.trailingAnchor.constraint(equalTo: guide.trailingAnchor),
            rootStack.bottomAnchor.constraint(equalTo: guide.bottomAnchor),
        ])
    }

    private func makeHeader() -> UIView {
        let header = UIView()
        header.backgroundColor = Theme.secondaryBackground

        lblTitle.font = Theme.Font.button
        lblTitle.textColor = Theme.label
        lblTitle.translatesAutoresizingMaskIntoConstraints = false

        // Hamburger on the right so the sync badge (anchored top-right by the base
        // VC's ostPositionBadgeAtMenu) sits over the icon, not the word.
        btnMenu.configureAsMenuButton(target: self, action: #selector(onRight(_:)))
        btnMenu.translatesAutoresizingMaskIntoConstraints = false

        // Sync-count badge, overlaid on the menu button (base VC drives its text via
        // `menuButton`/`badgeLabel` + `updateSyncBadge` / `ostPositionBadgeAtMenu`).
        syncBadgeLabel.backgroundColor = Theme.destructive
        syncBadgeLabel.textColor = .white
        syncBadgeLabel.font = .systemFont(ofSize: 12, weight: .bold)
        syncBadgeLabel.textAlignment = .center
        syncBadgeLabel.clipsToBounds = true
        syncBadgeLabel.isHidden = true
        syncBadgeLabel.frame = CGRect(x: 0, y: 0, width: 20, height: 20)
        syncBadgeLabel.layer.cornerRadius = 10
        // Thin ring in the header color so the badge reads as a floating corner
        // badge over the menu icon, not a blob sitting on it.
        syncBadgeLabel.layer.borderWidth = 2
        syncBadgeLabel.layer.borderColor = Theme.secondaryBackground.cgColor

        // Auto Sync caption + switch between the title and the menu button. The
        // title yields first so a long station name truncates instead of pushing
        // the switch out.
        let lblAutoSync = UILabel()
        lblAutoSync.text = "Auto Sync"
        lblAutoSync.font = Theme.Font.caption
        lblAutoSync.textColor = Theme.label
        lblAutoSync.setContentCompressionResistancePriority(.required, for: .horizontal)
        lblAutoSync.setContentHuggingPriority(.required, for: .horizontal)
        autoSyncSwitch.accessibilityLabel = "Auto Sync"
        autoSyncSwitch.isOn = AutoSyncController.shared.autoSyncEnabled
        autoSyncSwitch.addTarget(self, action: #selector(onAutoSyncSwitch(_:)), for: .valueChanged)
        autoSyncSwitch.setContentCompressionResistancePriority(.required, for: .horizontal)
        autoSyncSwitch.setContentHuggingPriority(.required, for: .horizontal)
        lblTitle.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        let headerStack = UIStackView(arrangedSubviews: [lblTitle, UIView(), lblAutoSync, autoSyncSwitch, btnMenu])
        headerStack.alignment = .center
        headerStack.spacing = 10
        headerStack.translatesAutoresizingMaskIntoConstraints = false
        header.addSubview(headerStack)
        header.addSubview(syncBadgeLabel)

        // Wire the base-VC sync-badge machinery to our programmatic views.
        menuButton = btnMenu
        badgeLabel = syncBadgeLabel

        NSLayoutConstraint.activate([
            header.heightAnchor.constraint(equalToConstant: 56),
            headerStack.leadingAnchor.constraint(equalTo: header.leadingAnchor, constant: 16),
            headerStack.trailingAnchor.constraint(equalTo: header.trailingAnchor, constant: -16),
            headerStack.centerYAnchor.constraint(equalTo: header.centerYAnchor),
        ])
        return header
    }

    private func makeBody() -> UIView {
        bodyStack.axis = .vertical
        bodyStack.spacing = 0

        bodyStack.addArrangedSubview(makeDisplayZone())
        let padContainer = makeNumberPadContainer()
        bodyStack.addArrangedSubview(padContainer)

        // In the vertical arrangement the display zone soaks up all spare height
        // and the pad sits at its compact intrinsic size — fine on iPhone, but
        // tiny keys on a tall iPad portrait screen. Guarantee the pad a minimum
        // share of the body; the landscape side-by-side arrangement (full-height
        // pad) satisfies this trivially, so portrait is what grows. Below
        // required so the display zone's content still wins if space is tight.
        let padShare = padContainer.heightAnchor.constraint(
            greaterThanOrEqualTo: bodyStack.heightAnchor, multiplier: 0.30)
        padShare.priority = UILayoutPriority(999)
        padShare.isActive = true
        return bodyStack
    }

    private func makeDisplayZone() -> UIView {
        let zone = UIView()
        zone.backgroundColor = Theme.background

        // Clock + time-of-day
        lblTime.font = Theme.Font.clock
        lblTime.textColor = Theme.label
        lblTime.textAlignment = .center

        lblTimeOfTheDay.font = Theme.Font.caption
        lblTimeOfTheDay.textColor = Theme.secondaryLabel
        lblTimeOfTheDay.textAlignment = .center

        // Bib field
        txtBibNumber.font = Theme.Font.bib
        txtBibNumber.textColor = Theme.label
        txtBibNumber.textAlignment = .center
        txtBibNumber.tintColor = .clear // hide the caret — the embedded number pad drives input
        txtBibNumber.keyboardType = .numberPad
        txtBibNumber.delegate = self
        txtBibNumber.placeholder = ""
        txtBibNumber.adjustsFontSizeToFitWidth = true
        txtBibNumber.minimumFontSize = 28
        // The embedded pad drives input; suppress the system keyboard.
        txtBibNumber.inputView = UIView()

        // Runner result line
        lblPersonAdded.font = Theme.Font.runnerName
        lblPersonAdded.textColor = Theme.label
        lblPersonAdded.textAlignment = .center
        lblPersonAdded.numberOfLines = 1
        lblPersonAdded.adjustsFontSizeToFitWidth = true
        lblPersonAdded.minimumScaleFactor = 0.6
        lblPersonAdded.text = "Enter Bib Number"
        // The runner name must never be the row the layout engine crushes (#15).
        lblPersonAdded.setContentCompressionResistancePriority(.required, for: .vertical)

        lblRunnerInfo.font = Theme.Font.button
        lblRunnerInfo.textColor = Theme.secondaryLabel
        lblRunnerInfo.textAlignment = .center

        lblSecondaryInfo.font = Theme.Font.field
        lblSecondaryInfo.textColor = Theme.secondaryLabel
        lblSecondaryInfo.textAlignment = .center
        lblSecondaryInfo.numberOfLines = 0

        lblAdded.font = Theme.Font.field
        lblAdded.textColor = Theme.secondaryLabel
        lblAdded.textAlignment = .center
        lblAdded.isHidden = true

        btnRefreshRoster.setTitle(BibNotFoundHint.actionTitle, for: .normal)
        btnRefreshRoster.setTitleColor(Theme.tint, for: .normal)
        btnRefreshRoster.titleLabel?.font = Theme.Font.field
        btnRefreshRoster.backgroundColor = .clear
        btnRefreshRoster.layer.borderWidth = 1
        btnRefreshRoster.layer.borderColor = Theme.separator.cgColor
        btnRefreshRoster.layer.cornerRadius = Theme.Metric.cornerRadius
        let refreshHeight = btnRefreshRoster.heightAnchor.constraint(greaterThanOrEqualToConstant: 44)
        refreshHeight.priority = UILayoutPriority(999)  // yields to UIStackView's hiding constraint
        refreshHeight.isActive = true
        btnRefreshRoster.isHidden = true
        btnRefreshRoster.addTarget(self, action: #selector(onRefreshRoster(_:)), for: .touchUpInside)

        runnerBadge.isHidden = true
        runnerBadge.isUserInteractionEnabled = true

        // Constant-height result slot so recording an entry swaps detail-lines →
        // badge WITHOUT changing height: the toggle/entry buttons below never shift.
        let resultSlot = makeResultSlot()

        for row in [lblTime, lblTimeOfTheDay, txtBibNumber, lblPersonAdded, resultSlot,
                    makeToggleRow(), makeEntryRow()] {
            displayStack.addArrangedSubview(row)
        }
        // Just above the number-pad keys' default 750, so on a short phone the pad
        // keys give up height before the clock or bib field do.
        for row in [lblTime, lblTimeOfTheDay, txtBibNumber] as [UIView] {
            row.setContentCompressionResistancePriority(UILayoutPriority(751), for: .vertical)
        }
        displayStack.axis = .vertical
        displayStack.alignment = .fill
        displayStack.spacing = 8
        displayStack.translatesAutoresizingMaskIntoConstraints = false
        displayStack.setCustomSpacing(2, after: lblTime)
        displayStack.setCustomSpacing(Layout.bibSpacingRegular, after: txtBibNumber)
        displayStack.setCustomSpacing(Layout.toggleSpacingRegular, after: toggleRow) // separate flags from the In/Out actions
        zone.addSubview(displayStack)

        NSLayoutConstraint.activate([
            displayStack.topAnchor.constraint(equalTo: zone.topAnchor, constant: 8),
            displayStack.leadingAnchor.constraint(equalTo: zone.leadingAnchor, constant: 16),
            displayStack.trailingAnchor.constraint(equalTo: zone.trailingAnchor, constant: -16),
            displayStack.bottomAnchor.constraint(lessThanOrEqualTo: zone.bottomAnchor, constant: -8),
        ])
        return zone
    }

    /// The constant-height area below the runner name. The bib-lookup detail lines
    /// (runner info / secondary / location) and the recorded-runner badge are
    /// overlaid in the same slot and pinned to it; the action methods toggle which
    /// one is shown. Because the slot height is fixed, showing the badge never
    /// reflows the layout — the toggle and entry buttons stay put.
    private func makeResultSlot() -> UIView {
        let slot = UIView()
        slot.translatesAutoresizingMaskIntoConstraints = false

        let secondaryStack = UIStackView(arrangedSubviews: [lblRunnerInfo, lblSecondaryInfo, lblAdded, btnRefreshRoster])
        secondaryStack.axis = .vertical
        secondaryStack.alignment = .fill
        secondaryStack.spacing = 2
        secondaryStack.translatesAutoresizingMaskIntoConstraints = false
        slot.addSubview(secondaryStack)

        runnerBadge.translatesAutoresizingMaskIntoConstraints = false
        // Confirm and Edit live in the badge's bottom button row; the host just
        // wires the actions and toggles their visibility.
        runnerBadge.confirmButton.addTarget(self, action: #selector(onConfirmEntry(_:)), for: .touchUpInside)
        runnerBadge.editButton.addTarget(self, action: #selector(onRunnerInfo(_:)), for: .touchUpInside)
        slot.addSubview(runnerBadge)

        let slotHeight = slot.heightAnchor.constraint(equalToConstant: Layout.resultSlotRegular)
        resultSlotHeight = slotHeight
        NSLayoutConstraint.activate([
            slotHeight,

            secondaryStack.leadingAnchor.constraint(equalTo: slot.leadingAnchor),
            secondaryStack.trailingAnchor.constraint(equalTo: slot.trailingAnchor),
            secondaryStack.centerYAnchor.constraint(equalTo: slot.centerYAnchor),

            runnerBadge.leadingAnchor.constraint(equalTo: slot.leadingAnchor),
            runnerBadge.trailingAnchor.constraint(equalTo: slot.trailingAnchor),
            runnerBadge.topAnchor.constraint(equalTo: slot.topAnchor),
            runnerBadge.bottomAnchor.constraint(equalTo: slot.bottomAnchor),
        ])
        return slot
    }

    private func makeToggleRow() -> UIView {
        styleToggle(btnStopped, title: "Dropping")
        styleToggle(btnPacer, title: "With pacer")
        btnStopped.addTarget(self, action: #selector(onBtnStopped(_:)), for: .touchUpInside)
        btnPacer.addTarget(self, action: #selector(onButtonPacer(_:)), for: .touchUpInside)

        toggleRow.axis = .horizontal
        toggleRow.distribution = .fillEqually
        toggleRow.spacing = 10
        toggleRow.addArrangedSubview(btnStopped)
        toggleRow.addArrangedSubview(btnPacer)
        return toggleRow
    }

    private func styleToggle(_ button: UIButton, title: String) {
        button.setTitle(title, for: .normal)
        button.titleLabel?.font = Theme.Font.field
        button.titleLabel?.adjustsFontSizeToFitWidth = true
        button.titleLabel?.minimumScaleFactor = 0.7
        button.setTitleColor(Theme.label, for: .normal)
        button.layer.cornerRadius = Theme.Metric.cornerRadius
        button.layer.borderWidth = 1
        button.layer.borderColor = Theme.separator.cgColor
        // Leading checkbox makes these read as on/off flags, distinct from the
        // solid In/Out action buttons directly below.
        button.setImage(Self.checkboxImage(on: false), for: .normal)
        button.setImage(Self.checkboxImage(on: true), for: .selected)
        button.imageView?.contentMode = .center
        button.contentEdgeInsets = UIEdgeInsets(top: 0, left: 12, bottom: 0, right: 18)
        button.titleEdgeInsets = UIEdgeInsets(top: 0, left: 8, bottom: 0, right: -8)
        refreshToggleStyle(button)
        let h = button.heightAnchor.constraint(equalToConstant: Layout.toggleRegular)
        h.isActive = true
        toggleHeights.append(h)
    }

    /// Neutral pill when off; a subtle tint wash when on — never the solid fill of
    /// the entry buttons, so it stays legible as a checkbox rather than an action.
    private func refreshToggleStyle(_ button: UIButton) {
        button.backgroundColor = button.isSelected
            ? Theme.tint.withAlphaComponent(0.14)
            : Theme.secondaryBackground
    }

    /// Checkbox glyph: rounded outline when off, filled tint with a white check when
    /// on. (Baked image — colors don't re-resolve on a light/dark switch, matching
    /// the file's other cgColor uses.)
    private static func checkboxImage(on: Bool) -> UIImage {
        UIGraphicsImageRenderer(size: CGSize(width: 24, height: 24)).image { _ in
            let box = UIBezierPath(roundedRect: CGRect(x: 1.5, y: 1.5, width: 21, height: 21), cornerRadius: 6)
            if on {
                Theme.tint.setFill(); box.fill()
                let check = UIBezierPath()
                check.move(to: CGPoint(x: 6.5, y: 12.5))
                check.addLine(to: CGPoint(x: 10.5, y: 16.5))
                check.addLine(to: CGPoint(x: 17.5, y: 7.5))
                check.lineWidth = 2.4
                check.lineCapStyle = .round
                check.lineJoinStyle = .round
                UIColor.white.setStroke(); check.stroke()
            } else {
                box.lineWidth = 1.8
                Theme.secondaryLabel.setStroke(); box.stroke()
            }
        }.withRenderingMode(.alwaysOriginal)
    }

    private func makeEntryRow() -> UIView {
        styleEntryButton(btnLeft, tag: 1, badge: lblInTimeBadge)
        styleEntryButton(btnRight, tag: 2, badge: lblOutTimeBadge)

        entryRow.axis = .horizontal
        entryRow.distribution = .fillEqually
        entryRow.spacing = 8
        entryRow.addArrangedSubview(btnLeft)
        entryRow.addArrangedSubview(btnRight)

        let h = btnLeft.heightAnchor.constraint(equalToConstant: Theme.Metric.buttonHeight + 16)
        h.isActive = true
        entryButtonHeight = h
        btnRight.heightAnchor.constraint(equalTo: btnLeft.heightAnchor).isActive = true
        return entryRow
    }

    private func styleEntryButton(_ button: UIButton, tag: Int, badge: UILabel) {
        button.tag = tag
        button.titleLabel?.font = Theme.Font.button
        button.titleLabel?.textAlignment = .center
        button.titleLabel?.numberOfLines = 2
        button.setTitleColor(.white, for: .normal)
        button.backgroundColor = Theme.tint
        button.layer.cornerRadius = Theme.Metric.cornerRadius
        button.addTarget(self, action: #selector(onEntryButton(_:)), for: .touchUpInside)

        // Count badge overlaid in the top-right corner.
        badge.font = Theme.Font.caption
        badge.textColor = .white
        badge.backgroundColor = Theme.destructive
        badge.textAlignment = .center
        badge.clipsToBounds = true
        badge.layer.cornerRadius = 11
        badge.isHidden = true
        badge.translatesAutoresizingMaskIntoConstraints = false
        button.addSubview(badge)
        NSLayoutConstraint.activate([
            badge.widthAnchor.constraint(equalToConstant: 22),
            badge.heightAnchor.constraint(equalToConstant: 22),
            badge.topAnchor.constraint(equalTo: button.topAnchor, constant: 4),
            badge.trailingAnchor.constraint(equalTo: button.trailingAnchor, constant: -4),
        ])
    }

    private func makeNumberPadContainer() -> UIView {
        let container = UIView()
        container.backgroundColor = Theme.background
        numberPad.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(numberPad)
        NSLayoutConstraint.activate([
            numberPad.topAnchor.constraint(equalTo: container.topAnchor, constant: 4),
            numberPad.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 4),
            numberPad.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -4),
            numberPad.bottomAnchor.constraint(equalTo: container.bottomAnchor, constant: -4),
        ])
        return container
    }

    // MARK: - Entry-button permutations

    /// Reproduces the data-driven setup from the old `viewWillAppear`: read
    /// `splitAttributes["entries"]`, filter `subSplitKind` in/out, then set button
    /// titles, visibility, and leftBitKey/rightBitKey identically. Layout is driven
    /// by hiding a button in the horizontal stack (no width math).
    private func configureEntryButtons() {
        let entries = (CurrentCourse.getCurrentCourse()?.splitAttributes as? [String: Any])?["entries"] as? [[String: Any]] ?? []
        let layout = entryButtonLayout(for: entries)
        btnLeft.isHidden = layout.leftHidden
        btnRight.isHidden = layout.rightHidden
        btnLeft.setTitle(layout.leftTitle, for: .normal)
        btnRight.setTitle(layout.rightTitle, for: .normal)
        leftBitKey = layout.leftBitKey
        rightBitKey = layout.rightBitKey
    }

    /// Title, In/Out buttons and pacer toggle for the current station. Safe to run on
    /// every appearance: it never touches a held entry.
    private func applyStationConfiguration() {
        lblTitle.text = CurrentCourse.getCurrentCourse()?.splitName
        configureEntryButtons()
        configurePacerToggle()
    }

    /// Called after Change Station. Live Entry may already be the drawer's center, in
    /// which case `viewWillAppear` never re-runs, so refresh the station UI and
    /// release any held entry, as `onConfirmEntry` does.
    @objc func reloadForCurrentStation() {
        applyStationConfiguration()
        AutoSyncController.shared.releaseHeldEntry()
        cleanData()
        lblPersonAdded.text = "Enter Bib Number"
    }

    private func configurePacerToggle() {
        let monitors = CurrentCourse.getCurrentCourse()?.monitorPacers?.boolValue == true
        btnPacer.isHidden = !monitors
    }

    // MARK: - Adaptivity

    /// Scale clock/bib/runner-name fonts and the entry-button height up on iPad, and
    /// flip the display-zone↔number-pad arrangement side-by-side in landscape. On a
    /// phone (height < 900) the display zone uses compact heights so it fits above
    /// the number pad with the Auto Sync strip showing (#15). No frame-math — only
    /// fonts, constraint constants, spacings and the body stack axis change.
    private func applyAdaptiveSizing() {
        let isPad = traitCollection.userInterfaceIdiom == .pad
        let compact = !isPad && view.bounds.height < Layout.compactMaxHeight

        lblTime.font = isPad ? Theme.Font.resized(Theme.Font.clock, to: 52) : Theme.Font.clock
        txtBibNumber.font = isPad ? Theme.Font.resized(Theme.Font.bib, to: 96)
            : compact ? Theme.Font.resized(Theme.Font.bib, to: Layout.bibFontCompact) : Theme.Font.bib
        lblPersonAdded.font = isPad ? Theme.Font.resized(Theme.Font.runnerName, to: 34) : Theme.Font.runnerName
        entryButtonHeight?.constant = isPad ? 110
            : compact ? Theme.Metric.buttonHeight : Theme.Metric.buttonHeight + 16
        resultSlotHeight?.constant = compact ? Layout.resultSlotCompact : Layout.resultSlotRegular
        toggleHeights.forEach { $0.constant = compact ? Layout.toggleCompact : Layout.toggleRegular }
        lblTimeOfTheDay.isHidden = compact
        displayStack.setCustomSpacing(compact ? Layout.spacingCompact : Layout.bibSpacingRegular,
                                      after: txtBibNumber)
        displayStack.setCustomSpacing(compact ? Layout.spacingCompact : Layout.toggleSpacingRegular,
                                      after: toggleRow)

        let landscape = view.bounds.width > view.bounds.height
        let desiredAxis: NSLayoutConstraint.Axis = landscape ? .horizontal : .vertical
        if bodyStack.axis != desiredAxis {
            bodyStack.axis = desiredAxis
            bodyStack.distribution = landscape ? .fillEqually : .fill
        }
    }

    /// Runs only while the screen is visible (started in viewWillAppear, invalidated
    /// in viewWillDisappear). Block-based with [weak self] so it never retains the VC.
    private func startClock() {
        timer?.invalidate()
        onTick() // populate immediately so the clock doesn't flash empty on appear
        timer = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] _ in
            self?.onTick()
        }
    }

    private func onTick() {
        let date = Date()
        lblTime.text = Self.clockFormatter.string(from: date)
        lblTimeOfTheDay.text = Self.dayClockFormatter.string(from: date)
    }

    // MARK: - Actions

    @IBAction func onRight(_ sender: Any) {
        AppDelegate.getInstance()?.rightMenuVC.toggleRightSideMenuCompletion(nil)
    }

    @objc func cleanData() {
        lastEntry = nil
        runnerBadge.isHidden = true
        runnerBadge.confirmButton.isHidden = true
        runnerBadge.editButton.isHidden = true
        lblAdded.isHidden = true
        lblRunnerInfo.isHidden = true
        btnRefreshRoster.isHidden = true
        resetFlagToggles()
        txtBibNumber.text = nil
        lblInTimeBadge.isHidden = true
        lblOutTimeBadge.isHidden = true
    }

    @IBAction func onEntryButton(_ sender: Any) {
        txtBibNumber.removeObserver(self, forKeyPath: "text")
        // Re-add on every exit path so the observer count stays balanced with
        // deinit's removeObserver. An early return below would otherwise leave
        // the field unobserved and trap ("not registered") on teardown.
        defer { txtBibNumber.addObserver(self, forKeyPath: "text", options: [.new, .old], context: nil) }
        UIDevice.current.playInputClick()

        if !BibEntry.isRecordable(txtBibNumber.text) {
            OSTSound.shared().play("ost-remote-bib-not-found")
            return
        }

        lblOutTimeBadge.isHidden = true
        lblInTimeBadge.isHidden = true
        guard let course = CurrentCourse.getCurrentCourse(),
              let entry = EntryModel.mr_createEntity() as? EntryModel else { return }

        entry.bibNumber = txtBibNumber.text
        entry.bitKey = ((sender as? UIButton) == btnLeft) ? leftBitKey : rightBitKey

        // Capture the tap moment once so the recorded time is exact, not whatever
        // the ~10Hz clock tick last wrote (which could be up to 100ms stale).
        let now = Date()
        let timeString = Self.clockFormatter.string(from: now)
        entry.absoluteTime = EntryTimeFormat.absoluteTime(day: now, timeOfDay: timeString)
        entry.displayTime = timeString
        entry.withPacer = btnPacer.isSelected ? "true" : "false"
        entry.stoppedHere = btnStopped.isSelected ? "true" : "false"
        entry.courseName = course.eventName
        entry.splitName = course.splitName
        entry.combinedCourseId = course.eventId

        for dict in (course.dataEntryGroups as? [[String: Any]]) ?? [] {
            if (dict["title"] as? String) == course.splitName {
                let subEntries = dict["entries"] as? [[String: Any]] ?? []
                let tag = (sender as? UIView)?.tag ?? 0
                if tag == 1 {
                    entry.entryCourseId = racer?.eventId?.stringValue
                    entry.splitName = subEntries[0]["splitName"] as? String
                } else if tag == 2 {
                    entry.entryCourseId = racer?.eventId?.stringValue
                    entry.splitName = subEntries[1]["splitName"] as? String
                }
            }
        }

        entry.entryTime = now
        entry.timeEntered = now
        if let racer = racer { entry.fullName = racer.fullName }
        entry.source = "ost-remote-\(OSTSessionManager.getUUIDString() ?? "")"

        saveContext()

        lblRunnerInfo.isHidden = true
        btnRefreshRoster.isHidden = true
        lblAdded.isHidden = false
        lblPersonAdded.isHidden = false

        var entryName = entry.fullName
        let bibFound = !(entryName?.isEmpty ?? true)
        if !bibFound {
            entryName = "Bib not found"
            OSTSound.shared().play("ost-remote-bib-not-found")
        } else {
            if racer?.checkIfEffortShouldBe(inSplit: CurrentCourse.getCurrentCourse()?.splitName) == true {
                OSTSound.shared().play("click")
            } else {
                OSTSound.shared().play("ost-remote-bib-wrong-event-1")
            }
        }

        NotificationCenter.default.post(name: Self.didRegisterBibNotification, object: nil)

        lblPersonAdded.text = entryName ?? ""
        lblAdded.text = racer?.flexibleGeolocation ?? ""
        lastEntry = entry
        // Hold this entry out of Auto Sync until the user confirms or moves on.
        // (Recording the next runner overwrites the hold, releasing this one.)
        AutoSyncController.shared.holdEntry(entry)
        runnerBadge.isHidden = false
        runnerBadge.confirmButton.isHidden = false
        runnerBadge.editButton.isHidden = false
        runnerBadge.update(with: runnerBadgeViewModel(racer: racer, time: lblTime.text, bibNumber: txtBibNumber.text,
                                                      dropping: btnStopped.isSelected, withPacer: btnPacer.isSelected))
        lblAdded.text = ""
        lblSecondaryInfo.text = ""

        // Leave the flag toggles reflecting the recorded entry so they can be
        // toggled retroactively while it's in limbo (applyHeldEntryFlags). Typing
        // the next bib clears them (updateBibInfo).
        txtBibNumber.text = ""
    }

    func textField(_ textField: UITextField, shouldChangeCharactersIn range: NSRange, replacementString string: String) -> Bool {
        if string.rangeOfCharacter(from: CharacterSet.decimalDigits.inverted) != nil {
            return false
        }
        let current = (textField.text ?? "") as NSString
        // Prevent crashing undo bug
        if range.length + range.location > current.length {
            return false
        }
        let newLength = current.length + (string as NSString).length - range.length
        let accepted = newLength <= 4
        if !accepted {
            OSTSound.shared().play("ost-remote-keypress-negative")
        }
        return accepted
    }

    @IBAction func onRunnerInfo(_ sender: Any) {
        guard let lastEntry = lastEntry else { return }
        let editVC = OSTEditEntryViewController(nibName: nil, bundle: nil)
        present(editVC, animated: true)

        editVC.entryHasBeenDeletedBlock = { [weak self] in
            guard let self = self else { return }
            self.lastEntry = nil
            self.resetFlagToggles()
            AutoSyncController.shared.releaseHeldEntry()
            self.runnerBadge.isHidden = true
            self.runnerBadge.confirmButton.isHidden = true
            self.runnerBadge.editButton.isHidden = true
            self.lblAdded.isHidden = true
            self.btnRefreshRoster.isHidden = true
            self.lblPersonAdded.text = "Enter Bib Number"
            self.lblRunnerInfo.text = ""
            self.lblSecondaryInfo.text = ""
            self.lblAdded.text = ""
            self.lblRunnerInfo.textColor = Theme.destructive
            self.txtBibNumber.textColor = Theme.destructive
        }
        editVC.entryHasBeenUpdatedBlock = { [weak self] effort in
            guard let self = self else { return }
            let entryName = self.lastEntry?.fullName
            self.lblPersonAdded.text = (entryName?.isEmpty ?? true) ? "Bib not found" : effort?.fullName
            self.runnerBadge.update(with: self.runnerBadgeViewModel(racer: effort,
                                                                         time: self.lastEntry?.displayTime,
                                                                         bibNumber: self.lastEntry?.bibNumber,
                                                                         dropping: self.lastEntry?.stoppedHere == "true",
                                                                         withPacer: self.lastEntry?.withPacer == "true"))
            // Keep the toggles in sync with the edited entry so further limbo edits apply correctly.
            self.racer = effort
            self.btnPacer.isSelected = self.lastEntry?.withPacer == "true"
            self.btnStopped.isSelected = self.lastEntry?.stoppedHere == "true"
            self.refreshToggleStyle(self.btnPacer)
            self.refreshToggleStyle(self.btnStopped)
        }
        editVC.configure(withEntry: lastEntry)
    }

    /// Commit the held entry: release it to Auto Sync and reset the screen for the
    /// next bib. (Recording another runner or typing a new bib does this implicitly.)
    @objc func onConfirmEntry(_ sender: Any) {
        OSTSound.shared().play("click")
        AutoSyncController.shared.releaseHeldEntry()
        cleanData()
        lblRunnerInfo.isHidden = true
        lblPersonAdded.text = "Enter Bib Number"
    }

    @IBAction func onButtonPacer(_ sender: Any) {
        btnPacer.isSelected.toggle()
        refreshToggleStyle(btnPacer)
        OSTSound.shared().play("ost-remote-switch-1")
        applyHeldEntryFlags()
    }

    @IBAction func onBtnStopped(_ sender: Any) {
        btnStopped.isSelected.toggle()
        refreshToggleStyle(btnStopped)
        OSTSound.shared().play("ost-remote-switch-1")
        applyHeldEntryFlags()
    }

    private func resetFlagToggles() {
        btnPacer.isSelected = false
        btnStopped.isSelected = false
        refreshToggleStyle(btnPacer)
        refreshToggleStyle(btnStopped)
    }

    /// While a just-recorded entry is on screen (the "limbo" held state), the flag
    /// toggles edit that entry retroactively: apply them to the held entry, persist,
    /// and refresh the badge's chips. No-op when composing a new entry.
    private func applyHeldEntryFlags() {
        guard let entry = lastEntry else { return }
        entry.withPacer = btnPacer.isSelected ? "true" : "false"
        entry.stoppedHere = btnStopped.isSelected ? "true" : "false"
        saveContext()
        runnerBadge.update(with: runnerBadgeViewModel(racer: racer, time: entry.displayTime,
                                                      bibNumber: entry.bibNumber,
                                                      dropping: btnStopped.isSelected,
                                                      withPacer: btnPacer.isSelected))
    }

    override func observeValue(forKeyPath keyPath: String?, of object: Any?,
                               change: [NSKeyValueChangeKey: Any]?, context: UnsafeMutableRawPointer?) {
        updateBibInfo()
    }

    /// A roster refresh may have filled in the name of the held entry (recorded for a
    /// bib that was missing). Show it without releasing the hold.
    @objc private func onRosterRefreshed() {
        if lastEntry == nil {
            if !(txtBibNumber.text ?? "").isEmpty { updateBibInfo() }
            return
        }
        guard let entry = lastEntry, let name = entry.fullName, !name.isEmpty else { return }
        lblPersonAdded.text = name
        let effort = EffortModel.mr_findFirst(with: NSPredicate(format: "bibNumber == %@",
                                                                NSDecimalNumber(string: entry.bibNumber ?? ""))) as? EffortModel
        racer = effort
        runnerBadge.update(with: runnerBadgeViewModel(racer: effort, time: entry.displayTime,
                                                      bibNumber: entry.bibNumber,
                                                      dropping: entry.stoppedHere == "true",
                                                      withPacer: entry.withPacer == "true"))
    }

    @objc private func onRefreshRoster(_ sender: UIButton) {
        let bib = txtBibNumber.text
        btnRefreshRoster.isEnabled = false
        RosterRefresher.shared.refresh { [weak self] error in
            guard let self = self else { return }
            self.btnRefreshRoster.isEnabled = true
            if let error = error {
                OSTToast.show(message: error.localizedDescription, success: false)
            } else if self.txtBibNumber.text == bib {
                self.updateBibInfo()
            }
        }
    }

    private func updateBibInfo() {
        lblRunnerInfo.isHidden = false
        // Typing a new bib means the user has moved past the recorded entry: release
        // it to Auto Sync (no-op if nothing was held) and clear the flags so the next
        // entry starts fresh.
        let wasShowingHeldEntry = (lastEntry != nil)
        lastEntry = nil
        AutoSyncController.shared.releaseHeldEntry()
        if wasShowingHeldEntry { resetFlagToggles() }
        runnerBadge.isHidden = true
        runnerBadge.confirmButton.isHidden = true
        runnerBadge.editButton.isHidden = true
        lblAdded.isHidden = true
        btnRefreshRoster.isHidden = true
        lblOutTimeBadge.isHidden = true
        lblInTimeBadge.isHidden = true
        racer = nil
        lblRunnerInfo.textColor = Theme.secondaryLabel
        txtBibNumber.textColor = Theme.label

        let bib = txtBibNumber.text ?? ""
        if bib.isEmpty {
            lblPersonAdded.text = "Enter Bib Number"
            lblRunnerInfo.text = ""
            lblSecondaryInfo.text = ""
            lblAdded.text = ""
            return
        }

        let effort = EffortModel.mr_findFirst(with: NSPredicate(format: "bibNumber == %@", NSDecimalNumber(string: bib))) as? EffortModel

        guard let racer = effort else {
            lblRunnerInfo.text = "Bib Not Found"
            lblRunnerInfo.textColor = Theme.destructive
            txtBibNumber.textColor = Theme.destructive
            lblPersonAdded.text = ""
            lblSecondaryInfo.text = BibNotFoundHint.message
            btnRefreshRoster.isHidden = false
            return
        }

        self.racer = racer
        lblAdded.isHidden = false
        lblPersonAdded.text = racer.fullName
        lblAdded.text = racer.flexibleGeolocation
        lblRunnerInfo.text = ""

        var secondaryInfo = ""
        if let shortName = effortEventShortName(racer) { secondaryInfo += "\(shortName)\n" }
        if let gender = racer.gender { secondaryInfo += gender.capitalized }
        if let age = racer.age {
            secondaryInfo += (racer.gender != nil) ? " (\(age))" : "\(age)"
        }
        lblSecondaryInfo.text = secondaryInfo

        let course = CurrentCourse.getCurrentCourse()
        let multiLap = course?.multiLap?.boolValue ?? false

        func entryCount(bitKey: String?, splitName: String?) -> Int {
            EntryModel.mr_findAll(with: NSPredicate(format: "bitKey == %@ && bibNumber == %@ && combinedCourseId == %@ && splitName == %@",
                                                    bitKey ?? "", bib, course?.eventId ?? "", splitName ?? ""))?.count ?? 0
        }

        if entryCount(bitKey: leftBitKey, splitName: course?.splitName) > 0 {
            lblInTimeBadge.isHidden = false
            lblInTimeBadge.text = multiLap ? "\(entryCount(bitKey: leftBitKey, splitName: course?.splitName))" : "!"
        }
        if entryCount(bitKey: leftBitKey, splitName: btnLeft.titleLabel?.text) > 0 {
            lblInTimeBadge.isHidden = false
            lblInTimeBadge.text = multiLap ? "\(entryCount(bitKey: leftBitKey, splitName: btnLeft.titleLabel?.text))" : "!"
        }
        if entryCount(bitKey: rightBitKey, splitName: course?.splitName) > 0 {
            lblOutTimeBadge.isHidden = false
            lblOutTimeBadge.text = multiLap ? "\(entryCount(bitKey: rightBitKey, splitName: course?.splitName))" : "!"
        }
        if entryCount(bitKey: rightBitKey, splitName: btnRight.titleLabel?.text) > 0 {
            lblOutTimeBadge.isHidden = false
            lblOutTimeBadge.text = multiLap ? "\(entryCount(bitKey: rightBitKey, splitName: btnRight.titleLabel?.text))" : "!"
        }
    }

    private func effortEventShortName(_ effort: EffortModel) -> String? {
        let key = effort.eventId?.stringValue ?? ""
        return (CurrentCourse.getCurrentCourse()?.eventShortNames as? [String: String])?[key]
    }

    deinit {
        txtBibNumber.removeObserver(self, forKeyPath: "text")
    }

    // MARK: - Helpers

    private func runnerBadgeViewModel(racer: EffortModel?, time: String?, bibNumber: String?,
                                      dropping: Bool, withPacer: Bool) -> OSTRunnerBadgeViewModel {
        let viewModel = OSTRunnerBadgeViewModel()
        viewModel.bibNumber = bibNumber ?? ""
        viewModel.time = time ?? ""
        var caption = ""
        if let gender = racer?.gender { caption += gender.capitalized }
        if let age = racer?.age {
            caption += (racer?.gender != nil) ? " (\(age))" : "\(age)"
        }
        viewModel.caption = caption
        viewModel.dropping = dropping
        viewModel.withPacer = withPacer
        return viewModel
    }

    private func saveContext() {
        NSManagedObjectContext.mr_saveDefaultContext()
    }
}
