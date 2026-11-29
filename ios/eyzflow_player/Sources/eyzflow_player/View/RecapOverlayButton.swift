import UIKit

/// EYZFlow patch: the Recap button over AVKit's controls, which have no slot
/// for it. Dart shows it while it offers the recap; a tap only tells Dart
/// (`recapRequested`), which opens it.
///
/// It sits in the trailing column under AVKit's top bar, like the Cast
/// button (see CastOverlayButton for the measurements): in the Cast button's
/// place when that is hidden, else just below it.
@available(iOS 15.0, *)
final class RecapOverlayButton: UIButton {
    private var topConstraint: NSLayoutConstraint?

    /// Adds the button to AVKit's view, in the trailing column.
    static func install(in view: UIView) -> RecapOverlayButton {
        let button = RecapOverlayButton(type: .system)
        button.applyStyle()
        button.translatesAutoresizingMaskIntoConstraints = false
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
        button.place(belowCast: false)
        return button
    }

    /// In the Cast button's place, or the slot below it while Cast shows.
    func place(belowCast: Bool) {
        let step = CastOverlayButton.size + CastOverlayButton.gap
        topConstraint?.constant = CastOverlayButton.edge + step * (belowCast ? 2 : 1)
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
            systemName: "clock.arrow.circlepath",
            withConfiguration: UIImage.SymbolConfiguration(pointSize: 17, weight: .medium)
        )
        configuration.baseForegroundColor = .white
        configuration.cornerStyle = .capsule
        configuration.contentInsets = .zero
        self.configuration = configuration
        // AVKit's controls are dark whatever the app's appearance.
        overrideUserInterfaceStyle = .dark
    }

    private static func filledConfiguration() -> UIButton.Configuration {
        var configuration = UIButton.Configuration.filled()
        configuration.baseBackgroundColor = UIColor(white: 0, alpha: 0.45)
        return configuration
    }
}
