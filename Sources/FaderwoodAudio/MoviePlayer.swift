import AVFoundation
import FaderwoodCore

/// Shows the picture that belongs to a moment of the song. The song leads; the picture is put right whenever it strays.
@MainActor public final class MoviePlayer {
    public let player = AVPlayer(), layer = AVPlayerLayer()
    public private(set) var url: URL?
    private var wanted: Double?, seeking = false, shown: Double?, off = 0, settledAt = 0.0
    /// How often it had to be put right, for tests.
    private(set) var corrections = 0
    public init() {
        player.isMuted = true; player.automaticallyWaitsToMinimizeStalling = false; player.actionAtItemEnd = .pause; player.preventsDisplaySleepDuringVideoPlayback = true
        player.sourceClock = CMClockGetHostTimeClock()
        layer.player = player; layer.videoGravity = .resizeAspect; layer.isHidden = true
    }
    public func open(_ u: URL?) {
        guard u != url else { return }
        url = u; player.pause(); shown = nil; wanted = nil; seeking = false; off = 0; layer.isHidden = true
        player.replaceCurrentItem(with: u.map { let i = AVPlayerItem(asset: AVURLAsset(url: $0, options: [AVURLAssetPreferPreciseDurationAndTimingKey: true])); i.preferredForwardBufferDuration = 2; return i })
    }
    public var isReady: Bool { player.currentItem?.status == .readyToPlay }
    /// Call about thirty times a second. `seconds` is the place in the file that is heard now; nil outside the movie.
    public func follow(_ seconds: Double?, playing: Bool) {
        guard isReady else { return }
        guard let t = seconds else { if player.rate != 0 { player.pause() }; if !layer.isHidden { hide(true) }; shown = nil; return }
        if layer.isHidden { hide(false) }
        guard playing else {
            if player.rate != 0 { player.pause(); shown = nil }
            if shown.map({ abs($0 - t) > 0.001 }) ?? true { shown = t; seek(t) }
            return
        }
        shown = nil; wanted = nil
        let now = CACurrentMediaTime(), error = player.currentTime().seconds - t
        if player.rate == 0 || abs(error) > 0.2 { start(t, now); return }          // begun, or the song jumped
        off = abs(error) > 0.02 ? off + 1 : 0
        if off > 5, now - settledAt > 0.5 { start(t, now); corrections += 1 }
    }
    private func start(_ t: Double, _ now: Double) {
        guard now - settledAt > 0.1 || player.rate == 0 else { return }
        settledAt = now; off = 0
        player.setRate(1, time: CMTime(seconds: t, preferredTimescale: 48_000), atHostTime: CMClockGetTime(CMClockGetHostTimeClock()))
    }
    private func hide(_ h: Bool) { CATransaction.begin(); CATransaction.setDisableActions(true); layer.isHidden = h; CATransaction.commit() }
    /// One at a time: while the playhead is dragged only the newest place matters.
    private func seek(_ t: Double) {
        wanted = t; guard !seeking else { return }; seeking = true
        let item = player.currentItem
        player.seek(to: CMTime(seconds: t, preferredTimescale: 48_000), toleranceBefore: .zero, toleranceAfter: .zero) { [weak self] _ in Task { @MainActor [weak self] in
            guard let self, self.player.currentItem === item else { return }
            self.seeking = false; if let w = self.wanted, w != t, self.player.rate == 0 { self.seek(w) } else { self.wanted = nil }
        } }
    }
}

/// Small pictures for the timeline, made as they are needed.
@MainActor public final class MovieFrames {
    private var url: URL?, generator: AVAssetImageGenerator?, made: [Int: CGImage] = [:], asked: Set<Int> = []
    public private(set) var aspect: CGFloat = 16 / 9
    public var onChange: (() -> Void)?
    public init() {}
    public func open(_ u: URL?) {
        guard u != url else { return }
        generator?.cancelAllCGImageGeneration(); url = u; made = [:]; asked = []; generator = nil; guard let u else { return }
        let g = AVAssetImageGenerator(asset: AVURLAsset(url: u)); g.appliesPreferredTrackTransform = true; g.maximumSize = CGSize(width: 320, height: 96)
        g.requestedTimeToleranceBefore = CMTime(seconds: 0.5, preferredTimescale: 600); g.requestedTimeToleranceAfter = CMTime(seconds: 0.5, preferredTimescale: 600); generator = g
    }
    /// The picture at a time in the file; nil until it is ready.
    public func picture(_ seconds: Double) -> CGImage? {
        let k = Int((seconds * 1000).rounded()); if let i = made[k] { return i }
        guard let g = generator, !asked.contains(k), asked.count < 64 else { return nil }       // more are asked for as these arrive
        asked.insert(k); let from = url
        g.generateCGImagesAsynchronously(forTimes: [NSValue(time: CMTime(value: CMTimeValue(k), timescale: 1000))]) { _, image, _, _, _ in Task { @MainActor [weak self] in
            guard let self, self.url == from else { return }
            if let image { if self.made.count > 600 { self.made = [:] }; self.asked.remove(k); self.made[k] = image; self.aspect = CGFloat(image.width) / CGFloat(max(image.height, 1)); self.onChange?() }
        } }
        return nil
    }
}
