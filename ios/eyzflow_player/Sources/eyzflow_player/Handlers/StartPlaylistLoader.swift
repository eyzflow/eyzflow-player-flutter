import AVFoundation

/// Serves AVPlayer the master playlist with the start variant first (Dart's
/// `hlsStartVariant`, EYF-1003), under the stream's URL with a scheme of its
/// own. Only the master playlist comes from here: its URIs are absolute, so
/// media playlists, segments and FairPlay keys load as they always do. The
/// same as the EYZFlow iOS player's `StartPlaylistLoader`.
final class StartPlaylistLoader: NSObject, AVAssetResourceLoaderDelegate {
    static let scheme = "eyzflow-start"
    private static let queue = DispatchQueue(label: "com.eyzflow.player.start-playlist")
    private static var itemAssociationKey: UInt8 = 0

    /// The URL the asset opens.
    let url: URL
    private let playlist: Data

    init?(master: URL, playlist: String) {
        guard var components = URLComponents(url: master, resolvingAgainstBaseURL: false) else { return nil }
        components.scheme = Self.scheme
        guard let url = components.url else { return nil }
        self.url = url
        self.playlist = Data(playlist.utf8)
    }

    /// An asset that plays the reordered playlist, with the load's options
    /// (e.g. its headers).
    func makeAsset(options: [String: Any]?) -> AVURLAsset {
        let asset = AVURLAsset(url: url, options: options)
        asset.resourceLoader.setDelegate(self, queue: Self.queue)
        return asset
    }

    /// The asset holds its resource loader delegate weakly: the item keeps
    /// the loader for as long as it plays (a shared player can outlive the
    /// view that loaded it).
    func retain(by item: AVPlayerItem) {
        objc_setAssociatedObject(item, &Self.itemAssociationKey, self, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
    }

    func resourceLoader(
        _ resourceLoader: AVAssetResourceLoader,
        shouldWaitForLoadingOfRequestedResource loadingRequest: AVAssetResourceLoadingRequest
    ) -> Bool {
        guard loadingRequest.request.url == url else { return false }
        if let info = loadingRequest.contentInformationRequest {
            info.contentType = "public.m3u-playlist"
            info.contentLength = Int64(playlist.count)
            info.isByteRangeAccessSupported = false
        }
        if let dataRequest = loadingRequest.dataRequest {
            let start = min(max(Int(dataRequest.requestedOffset), 0), playlist.count)
            let end = dataRequest.requestsAllDataToEndOfResource
                ? playlist.count
                : min(start + dataRequest.requestedLength, playlist.count)
            dataRequest.respond(with: playlist.subdata(in: start..<end))
        }
        loadingRequest.finishLoading()
        return true
    }
}
