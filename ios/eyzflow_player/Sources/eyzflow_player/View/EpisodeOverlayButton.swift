import UIKit

/// EYZFlow patch: the Next episode and Episodes buttons over AVKit's
/// controls (EYF-557), which have no slot for them. Dart shows them on an
/// episode of a series it knows; a tap only tells Dart
/// (`nextEpisodeRequested`, `episodesRequested`).
///
/// They sit in the trailing column under AVKit's top bar with the Cast and
/// Recap buttons (see CastOverlayButton for the measurements), each in the
/// next free slot.
@available(iOS 15.0, *)
final class EpisodeOverlayButton: UIButton {
    enum Kind {
        case next
        case episodes
    }

    private(set) var kind: Kind = .next
    private var topConstraint: NSLayoutConstraint?

    /// Adds a button of [kind] to AVKit's view, in the trailing column.
    static func install(_ kind: Kind, in view: UIView) -> EpisodeOverlayButton {
        let button = EpisodeOverlayButton(type: .system)
        button.kind = kind
        button.applyStyle()
        button.translatesAutoresizingMaskIntoConstraints = false
        button.isHidden = true
        view.addSubview(button)
        let guide = view.safeAreaLayoutGuide
        let size = CastOverlayButton.size
        let top = button.topAnchor.constraint(equalTo: guide.topAnchor, constant: 0)
        button.topConstraint = top
        NSLayoutConstraint.activate([
            top,
            button.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -CastOverlayButton.edge),
            button.widthAnchor.constraint(equalToConstant: size),
            button.heightAnchor.constraint(equalToConstant: size),
        ])
        button.place(slot: 1)
        return button
    }

    /// In the column's [slot]th place (1 is the Cast button's).
    func place(slot: Int) {
        let step = CastOverlayButton.size + CastOverlayButton.gap
        topConstraint?.constant = CastOverlayButton.edge + step * CGFloat(slot)
    }

    private func applyStyle() {
        var configuration: UIButton.Configuration
        #if compiler(>=6.2)
            if #available(iOS 26, *) {
                configuration = .glass()
            } else {
                configuration = Self.filledConfiguration()
            }
        #else
            configuration = Self.filledConfiguration()
        #endif
        configuration.image = UIImage(
            systemName: kind == .next ? "forward.end.fill" : "rectangle.stack",
            withConfiguration: UIImage.SymbolConfiguration(pointSize: 17, weight: .medium)
        )
        configuration.baseForegroundColor = .white
        configuration.cornerStyle = .capsule
        configuration.contentInsets = .zero
        self.configuration = configuration
        overrideUserInterfaceStyle = .dark
    }

    private static func filledConfiguration() -> UIButton.Configuration {
        var configuration = UIButton.Configuration.filled()
        configuration.baseBackgroundColor = UIColor(white: 0, alpha: 0.45)
        return configuration
    }
}
