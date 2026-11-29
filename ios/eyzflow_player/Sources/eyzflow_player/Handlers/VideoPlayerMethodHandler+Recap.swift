import Flutter
import UIKit

// EYZFlow patch: the Recap button over AVKit's controls (RecapOverlayButton).
// The Android counterpart is the fullscreen route's eyzflow_player_recap.
extension VideoPlayerView {
    func handleSetRecapButtonVisible(call: FlutterMethodCall, result: @escaping FlutterResult) {
        guard let arguments = call.arguments as? [String: Any],
              let visible = arguments["visible"] as? Bool else {
            result(FlutterError(code: "INVALID_ARGUMENTS", message: "Invalid arguments", details: nil))
            return
        }
        // Only over AVKit's own controls, as the Cast button.
        guard #available(iOS 15.0, *), !usesLightView, !isTextureBacked else {
            result(nil)
            return
        }
        let view = playerViewController.view!
        let button = view.subviews.compactMap { $0 as? RecapOverlayButton }.first
            ?? RecapOverlayButton.install(in: view)
        button.removeTarget(nil, action: nil, for: .touchUpInside)
        button.addTarget(self, action: #selector(recapButtonTapped), for: .touchUpInside)
        button.accessibilityLabel = arguments["label"] as? String ?? "Recap"
        button.isHidden = !visible
        placeRecapButton()
        view.bringSubviewToFront(button)
        result(nil)
    }

    /// Lines the Recap button up under the Cast button while that shows, and
    /// the episode buttons under those that show.
    @available(iOS 15.0, *)
    func placeRecapButton() {
        let view = playerViewController.view!
        let castShown = view.subviews.contains { ($0 as? CastOverlayButton)?.isHidden == false }
        let recap = view.subviews.compactMap({ $0 as? RecapOverlayButton }).first
        recap?.place(belowCast: castShown)
        var slot = (castShown ? 1 : 0) + (recap?.isHidden == false ? 1 : 0)
        let episodes = view.subviews.compactMap { $0 as? EpisodeOverlayButton }
        for kind in [EpisodeOverlayButton.Kind.next, .episodes] {
            guard let button = episodes.first(where: { $0.kind == kind }), !button.isHidden else { continue }
            slot += 1
            button.place(slot: slot)
        }
    }

    @objc func recapButtonTapped() {
        guard let controllerId = controllerId else { return }
        SharedPlayerManager.shared.sendControllerEvent(
            "recapRequested",
            data: [:],
            for: controllerId
        )
    }
}
