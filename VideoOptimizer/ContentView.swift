import SwiftUI

private extension Animation {
    static let appearanceFade = Animation.easeInOut(duration: 0.42)
}

struct ContentView: View {
    let session: Session
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var scheme

    private var background: Color { Color(.sRGB, white: dark ? 0.095 : 1) }
    private var ink: Color { Color(.sRGB, white: dark ? 1 : 0.07) }
    private var caption: Color { ink.opacity(0.66) }
    private var isResult: Bool { session.phase == .finished }
    private var multiple: Bool { session.receipts.count > 1 }
    private var dark: Bool { session.appearance == .dark || (session.appearance == .system && scheme == .dark) }

    var body: some View {
        VStack(spacing: 0) {
            header
            Bubble(session: session)
                .scaleEffect(isResult ? 0.68 : 0.82, anchor: .top)
                .frame(height: isResult ? 206 : 249, alignment: .top)
                .padding(.top, isResult ? 0 : 2)
            Text(session.headline)
                .font(.system(size: 30, weight: .semibold))
                .tracking(-0.65)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .contentTransition(reduceMotion ? .identity :
                      (session.busy ? .numericText(value: session.progress * 100) : .interpolate))
                .animation(reduceMotion ? nil : .timingCurve(0.23, 1, 0.32, 1, duration: 0.18),
                           value: session.headline)
                .padding(.top, 7)
            switch session.phase {
            case .idle: idle
            case .working: working
            case .finished: finished
            }
            Spacer(minLength: 4)
            footer.padding(.bottom, 19)
        }
        .frame(width: 440, height: 544)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .foregroundStyle(ink)
        .background(background)
        .animation(reduceMotion ? nil : .appearanceFade, value: dark)
        .contentShape(Rectangle())
        .dropDestination(for: URL.self) { urls, _ in
            session.open(urls)
        } isTargeted: { over in
            session.targeted = over && !session.stopping
        }
    }

    private var header: some View {
        HStack(alignment: .firstTextBaseline, spacing: 5) {
            Text("lessen.").font(.system(size: 20, weight: .bold)).tracking(-0.85)
            Text("Video").font(.system(size: 13, weight: .medium)).foregroundStyle(caption)
        }
        .frame(width: 400, height: 30)
        .overlay(alignment: .trailing) {
            HStack(spacing: 7) {
                if isResult {
                    Button("Done") { session.clear() }
                        .buttonStyle(Pill(compact: true)).help("Clear results  ⌘K")
                }
                AppearanceToggle(dark: dark, ink: ink) {
                    session.appearance = dark ? .light : .dark
                }
            }
        }
        .padding(.top, 29)
    }

    private var idle: some View {
        VStack(spacing: 0) {
            Text("Make smaller copies. Keep the originals.")
                .font(.system(size: 13)).foregroundStyle(caption)
                .padding(.top, 6)
            Button("Choose files") { session.choose() }
                .buttonStyle(Pill(primary: true)).padding(.top, 19)
            HStack(spacing: 14) {
                Menu {
                    ForEach(Preset.allCases) { mode in
                        Button { session.preset = mode } label: {
                            if mode == session.preset { Label(mode.rawValue, systemImage: "checkmark") }
                            else { Text(mode.rawValue) }
                        }
                    }
                } label: { ControlTitle(ink: ink, text: session.preset.rawValue) }
                .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                .accessibilityLabel("Quality, \(session.preset.rawValue)")
                .help(session.preset.hint)
                Divider().frame(height: 13)
                Menu {
                    Button { session.limitMB = nil } label: {
                        if session.limitMB == nil { Label("Auto", systemImage: "checkmark") }
                        else { Text("Auto") }
                    }
                    Divider()
                    ForEach([5, 10, 25, 50, 100], id: \.self) { value in
                        Button { session.limitMB = value } label: {
                            if session.limitMB == value { Label("\(value) MB", systemImage: "checkmark") }
                            else { Text("\(value) MB") }
                        }
                    }
                    Divider()
                    Button("Custom size…") { session.customLimit() }
                } label: {
                    ControlTitle(ink: ink, text: session.limitMB == nil ? "Target size" : "\(session.limitName) max")
                }
                .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                .accessibilityLabel("Target size, \(session.limitName)")
                .help("Maximum size for each video")
            }
            .padding(.top, 20)
            Text(session.limitMB == nil ? session.preset.hint : "Up to \(session.limitName) per video. Resolution may change.")
                .font(.system(size: 11.5)).foregroundStyle(caption).padding(.top, 6)
        }
    }

    private var working: some View {
        VStack(spacing: 0) {
            filename
            ProgressView(value: session.progress)
                .progressViewStyle(.linear).tint(ink)
                .frame(width: 212).padding(.top, 20)
                .accessibilityLabel("Current video")
            let count = session.inputs.count
            let status = session.attempt > 0 ? "Adjusting size" : "Optimizing"
            Text(count == 1 ? status : "\(status) \(session.receipts.count + 1) of \(count)")
                .font(.system(size: 12)).foregroundStyle(caption).padding(.top, 7)
            HStack(spacing: 10) {
                Button("Add files") { session.choose() }.buttonStyle(Pill())
                Button(count > 1 ? "Stop all" : "Stop") { session.stop() }.buttonStyle(Pill(primary: true))
            }
            .disabled(session.stopping).padding(.top, 17)
        }
    }

    private var filename: some View {
        Text(session.name)
            .font(.system(size: 13)).foregroundStyle(caption)
            .lineLimit(1).truncationMode(.middle).frame(maxWidth: 360)
            .help(session.name).padding(.top, 5)
    }

    @ViewBuilder
    private var finished: some View {
        filename
        if let item = session.result {
            HStack(spacing: 0) {
                metric("Original", Optimization.describe(item.originalBytes))
                Divider().frame(height: 27)
                metric("Optimized", Optimization.describe(item.finalBytes))
                Divider().frame(height: 27)
                metric("Saved", item.savedPercent)
            }
            .frame(height: 49).padding(.top, 18)
            HStack(spacing: 9) {
                Button("Show in Finder") { session.reveal() }
                    .buttonStyle(Pill(primary: true)).help(item.output.path)
                    .contextMenu {
                        if session.successCount > 1 {
                            Button("Show all in Finder") { session.reveal(all: true) }
                        }
                    }
                Button("Compare") { session.compare() }.buttonStyle(Pill())
            }
            .padding(.top, 19)
        } else {
            Text(session.current?.issue ?? "No copy was saved.")
                .font(.system(size: 13)).multilineTextAlignment(.center)
                .frame(width: 320, height: 50).lineLimit(3).padding(.top, 14)
            Button("Back to settings") { session.clear() }
                .buttonStyle(Pill(primary: true)).padding(.top, 15)
        }
        if multiple {
            HStack(spacing: 15) {
                Button { session.select(session.selected - 1) } label: {
                    Image(systemName: "chevron.left").frame(width: 24, height: 24).contentShape(Rectangle())
                }
                .buttonStyle(.plain).disabled(session.selected == 0).accessibilityLabel("Previous video")
                Menu {
                    ForEach(session.receipts.indices, id: \.self) { i in
                        let item = session.receipts[i]
                        Button { session.select(i) } label: {
                            Label(item.source.lastPathComponent, systemImage: item.result == nil ? "minus.circle" : "checkmark.circle")
                        }
                    }
                    if session.successCount > 1 {
                        Divider()
                        Button("Show all in Finder") { session.reveal(all: true) }
                    }
                } label: { ControlTitle(ink: ink, text: "\(session.selected + 1) of \(session.receipts.count)") }
                .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                Button { session.select(session.selected + 1) } label: {
                    Image(systemName: "chevron.right").frame(width: 24, height: 24).contentShape(Rectangle())
                }
                .buttonStyle(.plain).disabled(session.selected + 1 == session.receipts.count)
                .accessibilityLabel("Next video")
            }
            .font(.system(size: 12, weight: .medium)).padding(.top, 13)
        }
    }

    private func metric(_ title: String, _ number: String) -> some View {
        VStack(spacing: 4) {
            Text(title).font(.system(size: 12)).foregroundStyle(caption)
            Text(number).font(.system(size: 20, weight: .semibold)).tracking(-0.4)
                .lineLimit(1).minimumScaleFactor(0.72)
        }
        .frame(width: 116)
        .accessibilityElement(children: .combine)
    }

    private var footer: some View {
        HStack(spacing: 5) {
            if isResult && (multiple || session.stopped) {
                Text("\(session.successCount) of \(session.inputs.count) optimized")
                Text("·")
                Text(session.stopped ? "Stopped" : "Processed locally")
            } else {
                Image(systemName: "lock.fill").font(.system(size: 10))
                Text(isResult ? "Processed locally" : "Processed on this Mac")
            }
        }
        .font(.system(size: 11.5)).foregroundStyle(caption)
    }
}

private struct AppearanceToggle: View {
    let dark: Bool
    let ink: Color
    let action: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Button(action: action) {
            ZStack {
                Capsule()
                    .fill(ink.opacity(0.075))
                    .overlay { Capsule().strokeBorder(ink.opacity(0.14)) }
                Circle()
                    .fill(ink)
                    .frame(width: 22, height: 22)
                    .offset(x: dark ? 12 : -12)
                    .animation(reduceMotion ? nil : .spring(duration: 0.5, bounce: 0.2), value: dark)
                HStack(spacing: 0) {
                    symbol("sun.max", selected: !dark)
                    symbol("moon.stars", selected: dark)
                }
            }
            .frame(width: 54, height: 28)
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Dark mode")
        .accessibilityValue(dark ? "On" : "Off")
        .help(dark ? "Switch to light mode" : "Switch to dark mode")
    }

    private func symbol(_ name: String, selected: Bool) -> some View {
        Image(systemName: name)
            .font(.system(size: 10, weight: .semibold))
            .foregroundStyle(selected ? Color(.sRGB, white: dark ? 0 : 1) : ink.opacity(0.64))
            .frame(width: 24)
            .accessibilityHidden(true)
    }
}

private struct ControlTitle: View {
    let ink: Color
    let text: String
    var body: some View {
        HStack(spacing: 6) {
            Text(text).font(.system(size: 13, weight: .medium))
            Image(systemName: "chevron.down").font(.system(size: 9, weight: .semibold))
        }
        .frame(height: 22).foregroundStyle(ink).contentShape(Rectangle())
    }
}

struct Pill: ButtonStyle {
    var primary = false
    var compact = false
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    func makeBody(configuration: Configuration) -> some View {
        let ink = Color(.sRGB, white: scheme == .dark ? 1 : 0.07)
        let paper = Color(.sRGB, white: scheme == .dark ? 0 : 1)
        configuration.label
            .font(.system(size: compact ? 12 : 13, weight: .medium))
            .foregroundStyle(primary ? paper : ink)
            .padding(.horizontal, compact ? 12 : 18)
            .frame(height: compact ? 26 : 34)
            .background(Capsule().fill(primary ? ink : ink.opacity(0.075)))
            .contentShape(Capsule())
            .opacity(configuration.isPressed ? 0.75 : 1)
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.97 : 1)
            .animation(reduceMotion ? nil : .appearanceFade, value: scheme)
            .animation(reduceMotion ? nil : .timingCurve(0.23, 1, 0.32, 1, duration: 0.16), value: configuration.isPressed)
    }
}
