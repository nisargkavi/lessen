import AppKit
import AVFoundation
import Observation
import UniformTypeIdentifiers

struct Receipt {
    let source: URL
    let result: Optimization?
    let issue: String?
    let alreadySmall: Bool
}

@MainActor @Observable
final class Session {
    enum Phase { case idle, working, finished }

    enum Appearance: String, CaseIterable {
        case system = "System"
        case light = "Light"
        case dark = "Dark"

        var nativeAppearance: NSAppearance? {
            switch self {
            case .system: nil
            case .light: NSAppearance(named: .aqua)
            case .dark: NSAppearance(named: .darkAqua)
            }
        }
    }

    var appearance = Appearance(rawValue: UserDefaults.standard.string(forKey: "Appearance") ?? "") ?? .system {
        didSet {
            UserDefaults.standard.set(appearance.rawValue, forKey: "Appearance")
            onAppearanceChange?(appearance)
        }
    }
    var preset: Preset {
        didSet { UserDefaults.standard.set(preset.rawValue, forKey: "Preset") }
    }
    var limitMB: Int? {
        didSet { UserDefaults.standard.set(limitMB ?? 0, forKey: "LimitMB") }
    }
    private(set) var phase: Phase = .idle
    private(set) var inputs: [URL] = []
    private(set) var receipts: [Receipt] = []
    private(set) var selected = 0
    private(set) var progress = 0.0
    private(set) var attempt = 0
    private(set) var still: CGImage?
    private(set) var burst = 0
    private(set) var stopping = false
    private(set) var stopped = false
    private var remainingRatio = 1.0
    var targeted = false
    @ObservationIgnored private var export: Task<Void, Never>?
    @ObservationIgnored private var preview: Task<Void, Never>?
    @ObservationIgnored private var request = UUID()
    @ObservationIgnored var onAppearanceChange: ((Appearance) -> Void)?
    @ObservationIgnored var onBusyChange: ((Bool) -> Void)?
    @ObservationIgnored var onCompare: ((URL, Optimization) -> Void)?

    init() {
        preset = Preset(rawValue: UserDefaults.standard.string(forKey: "Preset") ?? "") ?? .balanced
        let saved = UserDefaults.standard.integer(forKey: "LimitMB")
        limitMB = (1...100_000).contains(saved) ? saved : nil
    }

    var busy: Bool { phase == .working }
    var current: Receipt? { receipts.indices.contains(selected) ? receipts[selected] : nil }
    var result: Optimization? { current?.result }
    var successCount: Int { receipts.lazy.filter { $0.result != nil }.count }
    var name: String {
        if busy, inputs.indices.contains(receipts.count) { return inputs[receipts.count].lastPathComponent }
        return current?.source.lastPathComponent ?? ""
    }
    var bubbleScale: CGFloat {
        let ratio = busy ? remainingRatio : (result?.ratio ?? 1)
        return max(0.46, pow(min(1, ratio), 0.28))
    }
    var limitName: String { limitMB.map { "\($0) MB" } ?? "Auto" }
    var headline: String {
        if targeted { return busy ? "Add to queue" : "Let go to optimize." }
        switch phase {
        case .idle: return "Drop a video."
        case .working:
            if stopping { return "Stopping…" }
            return progress > 0 ? "\(Int(progress * 100))%" : "Optimizing…"
        case .finished:
            if result != nil { return "Video optimized." }
            return current?.alreadySmall == true ? "Already compact." : "Couldn’t optimize."
        }
    }

    func customLimit() {
        let panel = NSAlert()
        panel.messageText = "Maximum size per video"
        panel.informativeText = "Enter a whole number from 1 to 100,000 MB. Lessen may reduce resolution to fit."
        let field = NSTextField(string: String(limitMB ?? 25))
        field.frame = NSRect(x: 0, y: 0, width: 255, height: 24)
        field.setAccessibilityLabel("Maximum size in megabytes")
        panel.accessoryView = field
        panel.addButton(withTitle: "Set limit")
        panel.addButton(withTitle: "Cancel")
        panel.window.initialFirstResponder = field
        while panel.runModal() == .alertFirstButtonReturn {
            if let value = Int(field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)),
               (1...100_000).contains(value) {
                limitMB = value
                break
            }
            panel.messageText = "Enter a whole number from 1 to 100,000"
            field.selectText(nil)
        }
    }

    func choose() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.movie, .video, .mpeg4Movie, .quickTimeMovie]
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = true
        panel.prompt = busy ? "Add" : "Optimize"
        panel.message = "Each smaller copy is saved next to its original."
        if panel.runModal() == .OK { open(panel.urls) }
    }

    @discardableResult
    func open(_ urls: [URL]) -> Bool {
        targeted = false
        guard !stopping, !urls.isEmpty, urls.allSatisfy(\.isFileURL) else { return false }
        if !busy { clear() }
        var seen = Set(inputs.map(\.standardizedFileURL))
        for url in urls where seen.insert(url.standardizedFileURL).inserted { inputs.append(url) }
        guard !busy else { return true }
        phase = .working
        onBusyChange?(true)
        let cap = limitMB.map { Int64($0) * 1_000_000 }
        export = Task { [weak self, preset] in
            await self?.processAll(preset: preset, limit: cap)
        }
        return true
    }

    // One encoder at a time. New drops append to the same run, and a bad input
    // only affects its own receipt. A stop never removes a finished copy.
    private func processAll(preset: Preset, limit: Int64?) async {
        while receipts.count < inputs.count && !Task.isCancelled {
            let source = inputs[receipts.count]
            let token = UUID()
            request = token
            progress = 0
            attempt = 0
            remainingRatio = 1
            loadPreview(source)
            do {
                let item = try await Optimizer.compress(source, preset: preset, maxBytes: limit) { [weak self] next in
                    Task { @MainActor [weak self] in
                        guard let self, self.request == token, self.busy, !self.stopping,
                              next.attempt > self.attempt ||
                              (next.attempt == self.attempt && next.fraction >= self.progress) else { return }
                        self.attempt = next.attempt
                        self.progress = next.fraction
                        self.remainingRatio = next.remainingRatio
                    }
                }
                receipts.append(Receipt(source: source, result: item, issue: nil, alreadySmall: false))
            } catch {
                if Task.isCancelled { break }
                let ns = error as NSError
                let message = ns.domain == AVFoundationErrorDomain
                    ? (ns.localizedFailureReason ?? "Choose a video your Mac can play.") : error.localizedDescription
                receipts.append(Receipt(source: source, result: nil, issue: message,
                                        alreadySmall: (error as? OptimizationError) == .noSavings))
            }
        }
        stopped = Task.isCancelled && receipts.count < inputs.count
        stopping = false
        export = nil
        phase = .finished
        if receipts.isEmpty {
            clear()
        } else {
            select(receipts.firstIndex { $0.result != nil } ?? 0)
        }
        onBusyChange?(false)
    }

    private func loadPreview(_ url: URL) {
        preview?.cancel()
        still = nil
        preview = Task { [weak self] in
            let image = await Optimizer.poster(for: url)
            if !Task.isCancelled { self?.still = image }
        }
    }

    func select(_ index: Int) {
        guard !busy, receipts.indices.contains(index) else { return }
        selected = index
        loadPreview(receipts[index].source)
    }

    func stop() {
        guard busy, !stopping else { return }
        stopping = true
        burst += 1
        preview?.cancel()
        export?.cancel()
    }

    func clear() {
        guard !busy else { return }
        preview?.cancel()
        preview = nil
        request = UUID()
        phase = .idle
        progress = 0
        remainingRatio = 1
        selected = 0
        inputs = []
        receipts = []
        stopped = false
        still = nil
        targeted = false
    }

    func reveal(all: Bool = false) {
        let files = all ? receipts.compactMap { $0.result?.output } : [result?.output].compactMap { $0 }
        let existing = files.filter { FileManager.default.fileExists(atPath: $0.path) }
        guard !existing.isEmpty else { missingFile(); return }
        NSWorkspace.shared.activateFileViewerSelecting(existing)
    }

    func compare() {
        guard let current, let result,
              FileManager.default.fileExists(atPath: result.output.path),
              FileManager.default.fileExists(atPath: current.source.path)
        else { missingFile(); return }
        onCompare?(current.source, result)
    }

    private func missingFile() {
        let alert = NSAlert()
        alert.messageText = "File unavailable"
        alert.informativeText = "One of these videos has moved or been deleted."
        alert.runModal()
    }
}
