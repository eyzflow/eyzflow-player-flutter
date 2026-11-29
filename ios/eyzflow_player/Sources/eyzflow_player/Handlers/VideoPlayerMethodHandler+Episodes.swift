import Flutter
import UIKit

// EYZFlow patch: the Next episode and Episodes buttons over AVKit's controls
// (EpisodeOverlayButton, EYF-557). The Android counterparts are the
// fullscreen route's eyzflow_player_next_episode and eyzflow_player_episodes.
extension VideoPlayerView {
    func handleSetEpisodeButtons(call: FlutterMethodCall, result: @escaping FlutterResult) {
        let arguments = call.arguments as? [String: Any] ?? [:]
        // Only over AVKit's own controls, as the Cast button.
        guard #available(iOS 15.0, *), !usesLightView, !isTextureBacked else {
            result(nil)
            return
        }
        let view = playerViewController.view!
        for (kind, label) in [
            (EpisodeOverlayButton.Kind.next, arguments["next"] as? String),
            (EpisodeOverlayButton.Kind.episodes, arguments["episodes"] as? String),
        ] {
            let existing = view.subviews.compactMap { $0 as? EpisodeOverlayButton }.first { $0.kind == kind }
            guard let label = label else {
                existing?.isHidden = true
                continue
            }
            let button = existing ?? EpisodeOverlayButton.install(kind, in: view)
            button.removeTarget(nil, action: nil, for: .touchUpInside)
            button.addTarget(
                self,
                action: kind == .next ? #selector(nextEpisodeButtonTapped) : #selector(episodesButtonTapped),
                for: .touchUpInside
            )
            button.accessibilityLabel = label
            button.isHidden = false
            view.bringSubviewToFront(button)
        }
        placeRecapButton()
        result(nil)
    }

    @objc func nextEpisodeButtonTapped() {
        guard let controllerId = controllerId else { return }
        SharedPlayerManager.shared.sendControllerEvent("nextEpisodeRequested", data: [:], for: controllerId)
    }

    @objc func episodesButtonTapped() {
        guard let controllerId = controllerId else { return }
        SharedPlayerManager.shared.sendControllerEvent("episodesRequested", data: [:], for: controllerId)
    }
}
