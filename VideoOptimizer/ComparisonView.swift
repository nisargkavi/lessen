import AVFoundation
import SwiftUI

/// Two muted players share a host-clock start time. While paused, exact seeks
/// make the split useful for inspecting fine detail and compression artifacts.
@Observable
private final class Comparison {
    let original: AVPlayer
    let optimized: AVPlayer
    var duration = 0.0
    var position = 0.0
    var fraction = 0.5
    var playing = false
    var failure = false
    var ready = false
    var aspect: CGFloat = 16 / 9
    var enlarged = false
    private var scrubbing = false
    private var resumeAfterScrub = false
    private var lastSync: CFTimeInterval = 0

    init(_ a: URL, _ b: URL) {
        original = AVPlayer(url: a)
        optimized = AVPlayer(url: b)
        for player in [original, optimized] {
            player.isMuted = true
            player.automaticallyWaitsToMinimizeStalling = false
            player.actionAtItemEnd = .pause
        }
    }

    var clock: String {
        func format(_ s: Double) -> String {
            let whole = Int(s)
            return String(format: "%d:%02d", whole / 60, whole % 60)
        }
        return "\(format(position)) / \(format(duration))"
    }

    func monitor() async {
        defer { pause() }
        guard let a = original.currentItem, let b = optimized.currentItem else { failure = true; return }
        while !Task.isCancelled {
            if a.status == .failed || b.status == .failed {
                failure = true
                return
            }
            if !ready, a.status == .readyToPlay, b.status == .readyToPlay {
                let seconds = min(a.duration.seconds, b.duration.seconds)
                if seconds.isFinite, seconds > 0 {
                    duration = seconds
                    ready = true
                    seek(min(duration * 0.15, 1))
                }
            }
            if a.presentationSize.height > 0 {
                let ratio = a.presentationSize.width / a.presentationSize.height
                if aspect != ratio { aspect = ratio }
            }
            if playing && !scrubbing {
                let time = original.currentTime().seconds
                let other = optimized.currentTime().seconds
                if time.isFinite && other.isFinite {
                    position = min(duration, max(0, time))
                    if max(time, other) >= duration - 0.015 {
                        pause()
                        position = duration
                    } else if abs(time - other) > 0.05 && CACurrentMediaTime() - lastSync > 0.5 {
                        start()
                    }
                }
            }
            do { try await Task.sleep(for: .milliseconds(playing ? 35 : 100)) }
            catch { return }
        }
    }

    func seek(_ time: Double) {
        position = min(duration, max(0, time))
        let frame = CMTime(seconds: min(position, max(0, duration - 0.01)), preferredTimescale: 60000)
        for player in [original, optimized] {
            player.seek(to: frame, toleranceBefore: .zero, toleranceAfter: .zero)
        }
    }

    func scrub(_ editing: Bool) {
        scrubbing = editing
        if editing {
            resumeAfterScrub = playing
            pause()
        } else if resumeAfterScrub { start() }
    }

    func toggle() {
        guard ready else { return }
        if playing {
            pause()
            seek(position)
        } else {
            if duration - position < 0.05 { seek(0) }
            start()
        }
    }

    private func start() {
        let frame = CMTime(seconds: position, preferredTimescale: 60000)
        let host = CMClockGetTime(CMClockGetHostTimeClock()) + CMTime(value: 1, timescale: 10)
        for player in [original, optimized] {
            player.setRate(1, time: frame, atHostTime: host)
        }
        playing = true
        lastSync = CACurrentMediaTime()
    }

    func pause() {
        original.pause()
        optimized.pause()
        playing = false
    }
}

struct ComparisonView: View {
    private let model: Comparison
    let result: Optimization

    init(source: URL, result: Optimization) {
        model = Comparison(source, result.output)
        self.result = result
    }

    var body: some View {
        VStack(spacing: 0) {
            GeometryReader { box in
                let w = min(box.size.width, box.size.height * model.aspect)
                let h = w / model.aspect
                ZStack {
                    ComparisonSurface(model: model, fraction: model.fraction, enlarged: model.enlarged)
                        .allowsHitTesting(false)
                    if model.ready {
                        HStack {
                            tag("Original", result.originalBytes)
                            Spacer(minLength: 0)
                            tag("Optimized", result.finalBytes)
                        }
                        .padding(12).frame(maxHeight: .infinity, alignment: .top)
                        .allowsHitTesting(false)
                        ZStack {
                            Rectangle().fill(.white).frame(width: 2).shadow(radius: 2)
                            Image(systemName: "arrow.left.and.right")
                                .font(.system(size: 13, weight: .semibold)).foregroundStyle(.black)
                                .frame(width: 34, height: 34).background(.white, in: Circle())
                                .shadow(color: .black.opacity(0.25), radius: 5, y: 2)
                        }
                        .position(x: w * model.fraction, y: h / 2)
                        .allowsHitTesting(false)
                        Color.clear.contentShape(Rectangle())
                            .gesture(DragGesture(minimumDistance: 0).onChanged {
                                model.fraction = max(0, min(1, $0.location.x / max(1, w)))
                            })
                            .accessibilityLabel("Comparison divider")
                            .accessibilityValue("\(Int(100 * model.fraction)) percent original")
                            .accessibilityAdjustableAction {
                                model.fraction = min(1, max(0, model.fraction + ($0 == .increment ? 0.05 : -0.05)))
                            }
                    } else if model.failure {
                        Text("Couldn’t play both videos. Reopen the files to try again.")
                    } else { ProgressView().controlSize(.small) }
                }
                .frame(width: w, height: h)
                .clipped()
                .frame(width: box.size.width, height: box.size.height)
            }
            HStack(spacing: 14) {
                Button { model.toggle() } label: {
                    Image(systemName: model.playing ? "pause.fill" : "play.fill").frame(width: 22, height: 22)
                }
                .keyboardShortcut(.space, modifiers: [])
                .accessibilityLabel(model.playing ? "Pause" : "Play")
                Slider(value: Binding(get: { model.position }, set: { model.seek($0) }),
                       in: 0...max(model.duration, 0.001), onEditingChanged: model.scrub)
                    .tint(.white).accessibilityLabel("Video position")
                Text(model.clock).monospacedDigit().font(.system(size: 12))
                Button { model.enlarged.toggle() } label: {
                    Text(model.enlarged ? "Fit" : "2×").frame(width: 28, height: 19)
                        .background(.white.opacity(0.14), in: Capsule())
                }
                .help("Toggle 2× zoom")
            }
            .buttonStyle(.plain).disabled(!model.ready)
            .padding(.horizontal, 18).frame(height: 54)
            .background(Color(white: 0.115))
        }
        .background(.black)
        .foregroundStyle(.white)
        .task { await model.monitor() }
        .onDisappear { model.pause() }
    }

    private func tag(_ title: String, _ bytes: Int64) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.system(size: 12, weight: .semibold))
            Text(Optimization.describe(bytes)).font(.system(size: 11))
        }
        .lineLimit(1).minimumScaleFactor(0.74)
        .padding(.horizontal, 9).padding(.vertical, 6)
        .background(.black.opacity(0.7), in: RoundedRectangle(cornerRadius: 8))
    }
}

private struct ComparisonSurface: NSViewRepresentable {
    let model: Comparison
    let fraction: CGFloat
    let enlarged: Bool
    func makeNSView(context: Context) -> SplitLayerView {
        let view = SplitLayerView()
        view.before.player = model.original
        view.after.player = model.optimized
        return view
    }
    func updateNSView(_ view: SplitLayerView, context: Context) {
        view.fraction = fraction
        view.enlarged = enlarged
        view.needsLayout = true
    }
}

private final class SplitLayerView: NSView {
    let before = AVPlayerLayer()
    let after = AVPlayerLayer()
    private let clip = CALayer()
    var fraction: CGFloat = 0.5
    var enlarged = false

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.masksToBounds = true
        clip.masksToBounds = true
        layer?.addSublayer(after)
        clip.addSublayer(before)
        layer?.addSublayer(clip)
        before.videoGravity = .resize
        after.videoGravity = .resize
    }

    required init?(coder: NSCoder) { nil }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        clip.frame = CGRect(x: 0, y: 0, width: bounds.width * fraction, height: bounds.height)
        let display = enlarged ? bounds.insetBy(dx: -bounds.width / 2, dy: -bounds.height / 2) : bounds
        before.frame = display
        after.frame = display
        CATransaction.commit()
    }
}
