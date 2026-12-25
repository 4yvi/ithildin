import AppKit
import LightCore

/// Plays the endless movement of work. Waking sixty times a second is dear for an app and nothing for the system, so the
/// frames are painted ahead in short reels and the system shows them on time. The app wakes six times a second, and
/// the light runs evenly even while the app is busy.
@MainActor
final class LightFilm {
    /// Everything the movement depends on, apart from the time.
    struct Take: Equatable {
        var scene: LightScene
        var settings: LightSettings

        fileprivate var framesInReel: Int { Int((LightFilm.reelMs * settings.work.framesPerSecond / 1000).rounded()) }
    }

    nonisolated private static let reelMs = 1000 / 6.0

    let layer = CALayer()
    /// Frames sent to the screen and frames that came too late, for `--bench`.
    private(set) var frames = 0
    private(set) var missed = 0

    private let screenWidth, scale: Double
    private var take: Take?
    private var tiles: [Tile] = []
    private var player: Task<Void, Never>?
    private var reel = 0
    private var endMs = 0.0

    /// A part of the right half of the light. The black inside of an open panel is not worth its memory.
    private struct Tile {
        let frame: CGRect
        /// The right half of the light and the same pictures turned over on the left.
        let layers = [CALayer(), CALayer()]
        /// Two reels: one is on the screen while the other is being painted.
        var reels: [[SurfaceBuffer]] = [[], []]
    }

    init(screenWidth: Double, scale: Double) {
        self.screenWidth = screenWidth
        self.scale = scale
        layer.actions = ["sublayers": NSNull()]
    }

    var isPlaying: Bool { take != nil }

    func resetCounters() {
        frames = 0
        missed = 0
    }

    func play(_ take: Take) {
        if take == self.take { return }
        let geometry = take.scene.geometry
        if geometry != self.take?.scene.geometry { cut(for: geometry) } else { tiles.forEach { $0.layers.forEach { $0.removeAllAnimations() } } }
        self.take = take
        player?.cancel()
        endMs = FrameClock.nowMs
        add()
        player = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                // The next reel is ready half a reel before it is needed.
                let wait = self.endMs - Self.reelMs / 2 - FrameClock.nowMs
                if wait > 0 { try? await Task.sleep(for: .milliseconds(wait), tolerance: .milliseconds(10)) }
                if !Task.isCancelled { self.add() }
            }
        }
    }

    func stop() {
        if take == nil { return }
        take = nil
        player?.cancel()
        player = nil
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        tiles.forEach { $0.layers.forEach { $0.removeFromSuperlayer() } }
        CATransaction.commit()
        tiles = []
    }

    private func cut(for geometry: NotchGeometry) {
        // Enough for the glow of a line, for the dots and for the crabs on the edge of the screen.
        let margin = 11.0, middle = screenWidth / 2, edge = (middle + geometry.width / 2).rounded(.up)
        let strip = min(geometry.height + margin, 48).rounded(.up), bottom = (geometry.height + margin).rounded(.up)
        var frames = [CGRect(x: middle, y: 0, width: middle, height: strip)]
        if bottom > strip {
            let top = max(strip, (geometry.height - geometry.radius - 2).rounded(.down))
            if top > strip { frames.append(CGRect(x: edge - margin, y: strip, width: 2 * margin, height: top - strip)) }
            frames.append(CGRect(x: middle, y: top, width: edge + margin - middle, height: bottom - top))
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        tiles.forEach { $0.layers.forEach { $0.removeFromSuperlayer() } }
        tiles = frames.map { frame in
            let tile = Tile(frame: frame)
            for (side, half) in zip([1.0, -1.0], tile.layers) {
                half.bounds = CGRect(origin: .zero, size: frame.size)
                half.position = CGPoint(x: middle + side * (frame.midX - middle), y: frame.midY)
                half.transform = CATransform3DMakeScale(side, 1, 1)
                half.contentsScale = scale
                layer.addSublayer(half)
            }
            return tile
        }
        CATransaction.commit()
    }

    /// Paints one reel and puts it after the one on the screen.
    private func add() {
        guard let take else { return }
        let now = FrameClock.nowMs
        if now > endMs + 1 {
            missed += Int(((now - endMs) / Self.reelMs * Double(take.framesInReel)).rounded(.up))
            endMs = now
        }
        let start = endMs, count = take.framesInReel, frameMs = Self.reelMs / Double(count)
        let lists = (0..<count).map {
            rightHalf(of: LightComposer.loop(take.scene, take.settings, nowMs: start + Double($0) * frameMs))
        }
        for index in tiles.indices {
            while tiles[index].reels[reel].count < count {
                guard let buffer = SurfaceBuffer(
                    frame: tiles[index].frame, scale: scale, screenWidth: screenWidth, island: .fill
                ) else {
                    // No memory for the picture: this reel is lost, the next one tries again in its own time.
                    missed += count
                    endMs = start + Self.reelMs
                    return
                }
                tiles[index].reels[reel].append(buffer)
            }
            for (buffer, list) in zip(tiles[index].reels[reel], lists) { buffer.paint(list) }
            let film = film(of: tiles[index].reels[reel].prefix(count), startMs: start)
            for half in tiles[index].layers { half.add(film, forKey: "reel \(reel)") }
        }
        reel = 1 - reel
        endMs = start + Self.reelMs
        frames += count
    }

    private func rightHalf(of list: [Primitive]) -> [Primitive] {
        let middle = screenWidth / 2
        return list.compactMap { primitive in
            switch primitive {
            case .stroke(let lines, let width, let color, let alpha):
                let right = lines.filter { $0.count >= 4 && max($0[0], $0[$0.count - 2]) > middle }
                return right.isEmpty ? nil : .stroke(points: right, width: width, color: color, alpha: alpha)
            case .rect(let x, _, let w, _, _, _): return x + w > middle ? primitive : nil
            case .shade, .island: return nil
            }
        }
    }

    private func film(of buffers: ArraySlice<SurfaceBuffer>, startMs: Double) -> CAKeyframeAnimation {
        let film = CAKeyframeAnimation(keyPath: "contents"), count = buffers.count
        film.values = buffers.map(\.surface)
        film.keyTimes = (0...count).map { NSNumber(value: Double($0) / Double(count)) }
        film.calculationMode = .discrete
        film.beginTime = layer.convertTime(startMs / 1000, from: nil)
        film.duration = Self.reelMs / 1000
        // The last frame holds until the next reel takes over.
        film.fillMode = .forwards
        film.isRemovedOnCompletion = false
        let rate = Float(Double(count) * 1000 / Self.reelMs)
        film.preferredFrameRateRange = CAFrameRateRange(minimum: rate, maximum: rate, preferred: rate)
        return film
    }
}
