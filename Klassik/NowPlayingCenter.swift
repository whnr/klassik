import MediaPlayer

/// What the lock screen, Control Center and the headphone buttons read. The system center is the one in the app;
/// a test reads a recording one.
@MainActor
protocol NowPlayingCenter: AnyObject {
    var nowPlayingInfo: [String: Any]? { get set }
    var playbackState: MPNowPlayingPlaybackState { get set }
}

extension MPNowPlayingInfoCenter: NowPlayingCenter {}
