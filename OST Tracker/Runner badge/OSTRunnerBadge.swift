import UIKit

/// Confirmation badge shown after a time is recorded: the bib number, the recorded
/// clock time (same `displayTime` the review/sync screen shows), the runner's
/// gender/age and any flag chips (Dropping / Pacer), plus a bottom row with a
/// secondary Edit button and a full-width Confirm button. Rebuilt
/// in the design system — replaces the old Obj-C/XIB green clipboard badge. Keeps the
/// `@objc` API the runner tracker calls: `OSTRunnerBadge(frame:)`, `update(with:)`,
/// `adjustFontSizes()`. The host wires `confirmButton` / `editButton` and toggles their visibility.
@objc(OSTRunnerBadge)
final class OSTRunnerBadge: UIView {

    private let leadingPanel = UIView()
    private let checkLabel = UILabel()
    private let bibLabel = UILabel()
    private let timeLabel = UILabel()
    private let captionLabel = UILabel()
    private let droppingChip = OSTRunnerBadge.makeChip("DROPPING", color: Theme.destructive)
    private let pacerChip = OSTRunnerBadge.makeChip("PACER", color: Theme.tint)
    private let chipRow = UIStackView()

    private let buttonRow = UIStackView()

    /// Commit action for the just-recorded entry. The host wires the target and
    /// toggles `isHidden`. Fills the bottom row beside Edit.
    let confirmButton = PrimaryButton(title: "Confirm", role: .success)

    /// Reopens the just-recorded entry for editing. Bordered secondary style so it
    /// reads as distinct from Confirm. The host wires the target and toggles `isHidden`.
    let editButton = UIButton(type: .system)

    private static let buttonHeight: CGFloat = 44

    override init(frame: CGRect) { super.init(frame: frame); build() }
    required init?(coder: NSCoder) { super.init(coder: coder); build() }

    /// Populates the badge from the view model. `caption` (gender/age) and the flag
    /// chips are shown only when present.
    @objc func update(with viewModel: OSTRunnerBadgeViewModel) {
        bibLabel.text = viewModel.bibNumber
        timeLabel.text = viewModel.time
        captionLabel.text = viewModel.caption
        captionLabel.isHidden = viewModel.caption.isEmpty
        droppingChip.isHidden = !viewModel.dropping
        pacerChip.isHidden = !viewModel.withPacer
        chipRow.isHidden = !(viewModel.dropping || viewModel.withPacer)
    }

    /// Retained for API compatibility with the runner tracker. Auto Layout + the
    /// labels' `adjustsFontSizeToFitWidth` handle sizing, so this is a no-op.
    @objc func adjustFontSizes() {}

    private func build() {
        layer.cornerRadius = Theme.Metric.cornerRadius
        clipsToBounds = true
        backgroundColor = Theme.success.withAlphaComponent(0.14)

        // Leading panel: solid success green with a checkmark + bib number in white.
        leadingPanel.backgroundColor = Theme.success
        leadingPanel.translatesAutoresizingMaskIntoConstraints = false

        checkLabel.text = "✓"
        checkLabel.font = .systemFont(ofSize: 22, weight: .bold)
        checkLabel.textColor = .white
        checkLabel.setContentHuggingPriority(.required, for: .horizontal)
        checkLabel.setContentCompressionResistancePriority(.required, for: .horizontal)

        bibLabel.font = .systemFont(ofSize: 30, weight: .bold)
        bibLabel.textColor = .white
        bibLabel.adjustsFontSizeToFitWidth = true
        bibLabel.minimumScaleFactor = 0.4

        // Bib row + flag chips beneath it, all in the roomy green panel (keeps the
        // detail column on the right uncramped).
        let bibRow = UIStackView(arrangedSubviews: [checkLabel, bibLabel])
        bibRow.spacing = 8
        bibRow.alignment = .center

        droppingChip.isHidden = true
        pacerChip.isHidden = true
        chipRow.axis = .horizontal
        chipRow.alignment = .center
        chipRow.spacing = 6
        chipRow.addArrangedSubview(droppingChip)
        chipRow.addArrangedSubview(pacerChip)
        chipRow.isHidden = true

        let leadingStack = UIStackView(arrangedSubviews: [bibRow, chipRow])
        leadingStack.axis = .vertical
        leadingStack.alignment = .center
        leadingStack.spacing = 2
        leadingStack.translatesAutoresizingMaskIntoConstraints = false
        leadingPanel.addSubview(leadingStack)

        // Detail column: time and caption, stacked and centered above the button row.
        timeLabel.font = .monospacedDigitSystemFont(ofSize: 28, weight: .bold)
        timeLabel.textColor = Theme.label
        timeLabel.adjustsFontSizeToFitWidth = true
        timeLabel.minimumScaleFactor = 0.4
        timeLabel.textAlignment = .center

        captionLabel.font = Theme.Font.caption
        captionLabel.textColor = Theme.secondaryLabel
        captionLabel.textAlignment = .center
        captionLabel.isHidden = true

        // The PrimaryButton default is 52pt; the badge's compact slot is 104pt, so use 44.
        for c in confirmButton.constraints where c.firstAttribute == .height {
            c.constant = OSTRunnerBadge.buttonHeight
        }
        confirmButton.isHidden = true

        editButton.setTitle("Edit", for: .normal)
        editButton.setTitleColor(Theme.tint, for: .normal)
        editButton.titleLabel?.font = Theme.Font.button
        editButton.backgroundColor = .clear
        editButton.layer.cornerRadius = Theme.Metric.cornerRadius
        editButton.layer.borderWidth = 1
        editButton.accessibilityLabel = "Edit recorded time"
        editButton.isHidden = true
        editButton.heightAnchor.constraint(equalToConstant: OSTRunnerBadge.buttonHeight).isActive = true
        refreshBorder()

        buttonRow.axis = .horizontal
        buttonRow.spacing = 8
        buttonRow.alignment = .fill
        buttonRow.translatesAutoresizingMaskIntoConstraints = false
        buttonRow.addArrangedSubview(editButton)
        buttonRow.addArrangedSubview(confirmButton)

        let detailStack = UIStackView(arrangedSubviews: [timeLabel, captionLabel])
        detailStack.axis = .vertical
        detailStack.alignment = .center
        detailStack.spacing = 2
        detailStack.translatesAutoresizingMaskIntoConstraints = false

        addSubview(leadingPanel)
        addSubview(detailStack)
        addSubview(buttonRow)

        // Priority 999 so UIStackView's hiding constraint (width 0) can win when hidden.
        let editWidth = editButton.widthAnchor.constraint(equalTo: buttonRow.widthAnchor, multiplier: 0.3)
        editWidth.priority = UILayoutPriority(999)

        NSLayoutConstraint.activate([
            editWidth,
            buttonRow.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 8),
            buttonRow.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -8),
            buttonRow.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -6),

            leadingPanel.leadingAnchor.constraint(equalTo: leadingAnchor),
            leadingPanel.topAnchor.constraint(equalTo: topAnchor),
            leadingPanel.bottomAnchor.constraint(equalTo: buttonRow.topAnchor, constant: -4),
            leadingPanel.widthAnchor.constraint(equalTo: widthAnchor, multiplier: 0.46),

            leadingStack.centerXAnchor.constraint(equalTo: leadingPanel.centerXAnchor),
            leadingStack.centerYAnchor.constraint(equalTo: leadingPanel.centerYAnchor),
            leadingStack.leadingAnchor.constraint(greaterThanOrEqualTo: leadingPanel.leadingAnchor, constant: 12),
            leadingStack.trailingAnchor.constraint(lessThanOrEqualTo: leadingPanel.trailingAnchor, constant: -12),

            detailStack.leadingAnchor.constraint(equalTo: leadingPanel.trailingAnchor, constant: 10),
            detailStack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -10),
            detailStack.centerYAnchor.constraint(equalTo: leadingPanel.centerYAnchor),
            detailStack.topAnchor.constraint(greaterThanOrEqualTo: topAnchor),
            detailStack.bottomAnchor.constraint(lessThanOrEqualTo: leadingPanel.bottomAnchor),
        ])
    }

    override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
        super.traitCollectionDidChange(previousTraitCollection)
        refreshBorder()
    }

    /// `layer.borderColor` is a CGColor and doesn't follow light/dark by itself.
    private func refreshBorder() {
        if #available(iOS 13.0, *) {
            editButton.layer.borderColor = Theme.separator.resolvedColor(with: traitCollection).cgColor
        } else {
            editButton.layer.borderColor = Theme.separator.cgColor
        }
    }

    /// A small rounded flag chip (e.g. "DROPPING", "PACER").
    private static func makeChip(_ text: String, color: UIColor) -> UILabel {
        let l = PaddedLabel()
        l.text = text
        l.font = .systemFont(ofSize: 10, weight: .bold)
        l.textColor = .white
        l.backgroundColor = color
        l.layer.cornerRadius = 7
        l.clipsToBounds = true
        l.setContentHuggingPriority(.required, for: .horizontal)
        l.setContentCompressionResistancePriority(.required, for: .horizontal)
        return l
    }
}

/// UILabel with horizontal padding, for pill-shaped chips.
private final class PaddedLabel: UILabel {
    private let insets = UIEdgeInsets(top: 2, left: 7, bottom: 2, right: 7)
    override func drawText(in rect: CGRect) { super.drawText(in: rect.inset(by: insets)) }
    override var intrinsicContentSize: CGSize {
        let s = super.intrinsicContentSize
        return CGSize(width: s.width + insets.left + insets.right, height: s.height + insets.top + insets.bottom)
    }
}
