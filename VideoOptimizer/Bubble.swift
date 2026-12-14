import MetalKit
import SwiftUI

struct Bubble: View {
    let session: Session
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private static let renderer: FilmRenderer? = {
        guard let device = MTLCreateSystemDefaultDevice(),
              let shader = Bundle.main.url(forResource: "Film", withExtension: "metal", subdirectory: "Shaders")
        else { return nil }
        return try? FilmRenderer(device: device, shaderURL: shader)
    }()

    var body: some View {
        ZStack {
            if let renderer = Self.renderer {
                FilmView(renderer: renderer, still: session.still, scale: session.bubbleScale,
                         targeted: session.targeted, working: session.busy, progress: session.progress,
                         burst: session.burst, reduceMotion: reduceMotion)
                    .allowsHitTesting(false)
            } else {
                fallback
            }
            Button {
                if session.busy { session.stop() }
                else if session.result != nil { session.compare() }
                else { session.choose() }
            } label: {
                Circle().fill(.clear).contentShape(Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(session.busy ? "Pop bubble to stop" :
                                    (session.result == nil ? "Choose a video" : "Compare videos"))
            .frame(width: 204 * session.bubbleScale, height: 204 * session.bubbleScale)
            .position(x: 220, y: 137 + 56 * (1 - session.bubbleScale))
        }
        .frame(width: 440, height: 304)
    }

    // Retain a useful preview on Macs where a Metal device is unavailable.
    private var fallback: some View {
        ZStack {
            if let image = session.still {
                Image(decorative: image, scale: 1).resizable().scaledToFill()
            }
            AngularGradient(colors: [.cyan, .pink, .yellow, .purple, .blue, .cyan], center: .center)
                .opacity(session.still == nil ? 0.26 : 0.12)
            RadialGradient(colors: [.white.opacity(0.6), .clear, .purple.opacity(0.4)],
                           center: .center, startRadius: 5, endRadius: 96)
        }
        .frame(width: 188, height: 188)
        .background(.white)
        .clipShape(Circle())
        .scaleEffect(session.bubbleScale)
        .position(x: 220, y: 137 + 56 * (1 - session.bubbleScale))
        .accessibilityHidden(true)
    }
}

private final class BubbleCanvas: MTKView {
    override var isOpaque: Bool { false }
}

private struct FilmView: NSViewRepresentable {
    let renderer: FilmRenderer
    let still: CGImage?
    let scale: CGFloat
    let targeted: Bool
    let working: Bool
    let progress: Double
    let burst: Int
    let reduceMotion: Bool

    func makeCoordinator() -> Animator { Animator(renderer: renderer, burst: burst) }

    func makeNSView(context: Context) -> MTKView {
        let view = BubbleCanvas(frame: CGRect(x: 0, y: 0, width: 440, height: 304), device: renderer.device)
        view.layer?.isOpaque = false
        view.clearColor = MTLClearColorMake(0, 0, 0, 0)
        view.colorPixelFormat = .bgra8Unorm
        view.colorspace = CGColorSpace(name: CGColorSpace.sRGB)
        view.preferredFramesPerSecond = 60
        view.delegate = context.coordinator
        return view
    }

    func updateNSView(_ view: MTKView, context: Context) {
        let animator = context.coordinator
        renderer.updatePoster(still)
        animator.target = [
            Float(scale), targeted ? 1 : 0,
            working ? Float(1 - 0.67 * progress) : 0,
            still == nil || targeted ? 0 : 1,
        ]
        if animator.burst != burst {
            animator.burst = burst
            animator.popped = reduceMotion ? nil : CACurrentMediaTime()
        }
        view.isPaused = reduceMotion
        view.enableSetNeedsDisplay = reduceMotion
        if reduceMotion { view.needsDisplay = true }
    }

    final class Animator: NSObject, MTKViewDelegate {
        private let renderer: FilmRenderer
        private let start = CACurrentMediaTime()
        private var last = CACurrentMediaTime()
        private let spring = Spring(duration: 0.5, bounce: 0.2)
        private var value: SIMD4<Float> = [1, 0, 0, 0]
        private var velocity = SIMD4<Float>.zero
        var target: SIMD4<Float> = [1, 0, 0, 0]
        var burst: Int
        var popped: CFTimeInterval?

        init(renderer: FilmRenderer, burst: Int) {
            self.renderer = renderer
            self.burst = burst
        }

        func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {}

        func draw(in view: MTKView) {
            guard view.isPaused || view.window?.occlusionState.contains(.visible) == true,
                  let drawable = view.currentDrawable else { return }
            let now = CACurrentMediaTime()
            let delta = min(now - last, 0.1)
            last = now
            if view.isPaused {
                value = target
                velocity = .zero
            } else {
                for i in 0..<4 {
                    var x = Double(value[i])
                    var v = Double(velocity[i])
                    spring.update(value: &x, velocity: &v, target: Double(target[i]), deltaTime: delta)
                    value[i] = Float(x)
                    velocity[i] = Float(v)
                }
            }
            var pop: Float = 0
            if let popped {
                pop = Float((now - popped) / 0.2)
                if pop >= 1 {
                    self.popped = nil
                    value = [0.9, 0, 0.6, 0]
                    velocity = .zero
                    pop = 0
                }
            }
            let time = view.isPaused ? 0 : Float(now - start)
            guard let commands = renderer.encode(to: drawable.texture, at: time, motion: value,
                                                  burst: pop, moving: !view.isPaused) else { return }
            commands.present(drawable)
            commands.commit()
        }
    }
}
