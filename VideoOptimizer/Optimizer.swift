import AVFoundation
import VideoToolbox
import Foundation

nonisolated enum Preset: String, CaseIterable, Identifiable, Sendable {
    case balanced = "Balanced"
    case smallest = "Smallest"
    case compatible = "Plays anywhere"

    var id: String { rawValue }

    var hint: String {
        switch self {
        case .balanced: "Keeps the resolution. Looks like the original."
        case .smallest: "Scales down to 1080p. Good for sending."
        case .compatible: "Plays on Windows and older devices."
        }
    }

    var codec: AVVideoCodecType { self == .compatible ? .h264 : .hevc }

    func dimensions(for source: CGSize) -> CGSize {
        let long = max(source.width, source.height)
        let short = min(source.width, source.height)
        let scale = self == .smallest ? min(1, 1920 / long, 1080 / short) : 1
        func even(_ n: CGFloat) -> CGFloat { max(2, (n * scale / 2).rounded() * 2) }
        return CGSize(width: even(source.width), height: even(source.height))
    }

    func bitRate(for size: CGSize, fps: Float, sourceRate: Float) -> Int {
        let samples = size.width * size.height * sqrt(Double(max(1, fps)) * 30)
        let (density, fraction): (Double, Double) = switch self {
        case .balanced: (0.073, 0.68)
        case .smallest: (0.033, 0.39)
        case .compatible: (0.115, 0.83)
        }
        let limit = sourceRate > 0 ? Double(sourceRate) * fraction : .infinity
        return Int(max(64_000, min(100_000_000, samples * density, limit)))
    }
}

nonisolated struct Optimization: Sendable {
    let output: URL
    let originalBytes: Int64
    let finalBytes: Int64

    var hardwareEncoded = false

    var ratio: Double { Double(finalBytes) / Double(max(1, originalBytes)) }
    var headline: String {
        let saving = Int(Double(originalBytes - finalBytes) * 100 / Double(max(1, originalBytes)))
        if saving == 0 { return "About the same size" }
        return saving > 0 ? "\(saving) % smaller" : "\(-saving) % larger"
    }

    var savedPercent: String {
        let saved = Double(originalBytes - finalBytes) * 100 / Double(max(1, originalBytes))
        return saved > 0 && saved < 1 ? "<1%" : "\(Int(saved))%"
    }

    static func describe(_ count: Int64) -> String {
        let units = ["bytes", "kB", "MB", "GB", "TB"]
        var v = Double(count)
        var i = 0
        while v >= 1000, i < units.count - 1 { v /= 1000; i += 1 }
        return v.formatted(.number.precision(.fractionLength(0...(v < 100 && i > 0 ? 1 : 0)))) + " " + units[i]
    }

    var summary: String { "\(Self.describe(originalBytes)) → \(Self.describe(finalBytes))" }
}

nonisolated enum OptimizationError: LocalizedError {
    case noVideo, unreadable, encode, output, location, tooSmall, noSavings

    var errorDescription: String? {
        switch self {
        case .tooSmall: "The video won’t fit at this size. Choose a larger limit or Auto and try again."
        case .noSavings: "A new copy would take up as much space as the original."
        case .noVideo: "Choose a movie with a readable video track."
        case .unreadable: "This movie couldn’t be read. Try another file."
        case .encode: "The video couldn’t be encoded with this preset."
        case .output: "The new video couldn’t be saved. Check the free space on your Mac."
        case .location: "Move the video to a folder you can write to and try again."
        }
    }
}

/// One rate budget for each movie, including AAC and MP4 overhead.
/// A budget guides encoding. Only the measured final file size decides whether to save.
nonisolated struct EncodingPlan: Sendable {
    var size: CGSize
    var videoRate: Int
    let audioRate: Int
    let fps: Float
    let duration: Double

    init(preset: Preset, dimensions: CGSize, fps: Float, sourceRate: Float, duration: Double,
         hasAudio: Bool, limit: Int64?) throws {
        self.fps = fps
        self.duration = duration
        size = preset.dimensions(for: dimensions)
        let normal = preset.bitRate(for: size, fps: fps, sourceRate: sourceRate)
        let sound = hasAudio ? (preset == .smallest ? 80_000 : 128_000) : 0
        guard let limit else {
            audioRate = sound
            videoRate = normal
            return
        }
        guard limit > 0 else { throw OptimizationError.tooSmall }
        let rate = (Double(limit) * 0.965 - 4096) * 8 / duration
        audioRate = hasAudio ? min(sound, rate < 250_000 ? 64_000 : (rate < 500_000 ? 80_000 : sound)) : 0
        guard rate >= Double(audioRate + 32_000) else { throw OptimizationError.tooSmall }
        videoRate = Int(min(rate - Double(audioRate), Double(normal)))
        if videoRate < normal { fitResolution() }
    }

    mutating func tighten(limit: Int64, measured: Int64, attempt: Int) throws {
        let audioBytes = Double(audioRate) * duration / 8
        let videoBudget = max(0, Double(limit) - audioBytes - 4096)
        let videoBytes = max(1, Double(measured) - audioBytes)
        let factor = min(0.85, videoBudget / videoBytes * 0.90)
        videoRate = max(32_000, Int(Double(videoRate) * factor))
        let before = size
        fitResolution()
        // Hardware encoders can hit a per-frame floor at low bitrates.
        // Reduce the pixel count if adjusting the bitrate alone would stall.
        if size == before || attempt > 0 { scale(by: max(0.5, min(0.80, sqrt(factor)))) }
        if size == before && videoRate == 32_000 { throw OptimizationError.tooSmall }
    }

    private mutating func fitResolution() {
        let pixels = size.width * size.height
        let qualityRate = pixels * sqrt(Double(max(1, fps)) * 30) * 0.021
        if qualityRate > Double(videoRate) { scale(by: sqrt(Double(videoRate) / qualityRate)) }
    }

    private mutating func scale(by factor: Double) {
        let safe = min(1, max(factor, 160 / min(size.width, size.height)))
        size.width = (size.width * safe / 2).rounded() * 2
        size.height = (size.height * safe / 2).rounded() * 2
    }
}

nonisolated enum Optimizer {
    struct Progress: Sendable {
        let fraction: Double
        let remainingRatio: Double
        let attempt: Int
    }

    // AVAssetWriter may spool the encoded data into an auxiliary file before
    // assembling a fast-start MP4. Count the largest file in this job's directory.
    private static func writtenBytes(in folder: URL) -> Int {
        let files = try? FileManager.default.contentsOfDirectory(
            at: folder, includingPropertiesForKeys: [.fileSizeKey]
        )
        return files?.compactMap { try? $0.resourceValues(forKeys: [.fileSizeKey]).fileSize }.max() ?? 0
    }

    @concurrent
    static func poster(for source: URL) async -> CGImage? {
        let generator = AVAssetImageGenerator(asset: AVURLAsset(url: source))
        generator.maximumSize = CGSize(width: 768, height: 768)
        generator.appliesPreferredTrackTransform = true
        return try? await generator.image(at: CMTime(seconds: 0.15, preferredTimescale: 600)).image
    }

    @concurrent
    static func compress(_ source: URL, preset: Preset, maxBytes: Int64? = nil,
                         progress: @escaping @Sendable (Progress) -> Void) async throws -> Optimization {
        try Task.checkCancellation()
        guard source.isFileURL else { throw OptimizationError.unreadable }
        let file = try source.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey])
        guard file.isRegularFile == true, let bytes = file.fileSize, bytes > 0 else {
            throw OptimizationError.unreadable
        }

        let asset = AVURLAsset(url: source, options: [AVURLAssetPreferPreciseDurationAndTimingKey: true])
        guard let track = try await asset.loadTracks(withMediaType: .video).first else {
            throw OptimizationError.noVideo
        }
        let audio = try await asset.loadTracks(withMediaType: .audio)
        let duration = try await asset.load(.duration).seconds
        let (naturalSize, transform, rate, fps) = try await track.load(
            .naturalSize, .preferredTransform, .estimatedDataRate, .nominalFrameRate
        )
        guard duration.isFinite, duration > 0, naturalSize.width > 0, naturalSize.height > 0, fps.isFinite, fps >= 0, fps < 10000 else {
            throw OptimizationError.unreadable
        }

        let directory = source.deletingLastPathComponent()
        guard FileManager.default.isWritableFile(atPath: directory.path) else { throw OptimizationError.location }
        // Keep the encoder's intermediate files together on the same volume as the destination.
        let scratch = directory.appendingPathComponent(".lessen-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: false,
                                                attributes: [.posixPermissions: 0o700])
        defer { try? FileManager.default.removeItem(at: scratch) }
        var plan = try EncodingPlan(preset: preset, dimensions: naturalSize, fps: fps, sourceRate: rate,
                                    duration: duration, hasAudio: !audio.isEmpty, limit: maxBytes)
        var hardware = true
        for attempt in 0...2 {
            try Task.checkCancellation()
            let staging = scratch.appendingPathComponent("pass-\(attempt).mp4")
            let length: Int
            do {
                length = try await encode(asset: asset, track: track, audio: audio, preset: preset, plan: plan,
                                          naturalSize: naturalSize, transform: transform, bytes: bytes,
                                          staging: staging, attempt: attempt, hardware: hardware, progress: progress)
            } catch {
                try Task.checkCancellation()
                guard hardware, (error as? OptimizationError) == .encode ||
                        (error as NSError).domain == AVFoundationErrorDomain else { throw error }
                // Some formats or busy media engines cannot start a hardware session.
                hardware = false
                try? FileManager.default.removeItem(at: staging)
                length = try await encode(asset: asset, track: track, audio: audio, preset: preset, plan: plan,
                                          naturalSize: naturalSize, transform: transform, bytes: bytes,
                                          staging: staging, attempt: attempt, hardware: false, progress: progress)
            }
            try Task.checkCancellation()
            if let limit = maxBytes, Int64(length) > limit {
                guard attempt < 2 else { throw OptimizationError.tooSmall }
                try FileManager.default.removeItem(at: staging)
                try plan.tighten(limit: limit, measured: Int64(length), attempt: attempt)
                continue
            }
            guard length < bytes else { throw OptimizationError.noSavings }
            let target = try publish(staging, nextTo: source)
            return Optimization(output: target, originalBytes: Int64(bytes), finalBytes: Int64(length),
                                hardwareEncoded: hardware)
        }
        throw OptimizationError.tooSmall
    }

    private static func encode(asset: AVURLAsset, track: AVAssetTrack, audio: [AVAssetTrack], preset: Preset,
                               plan: EncodingPlan, naturalSize: CGSize, transform: CGAffineTransform, bytes: Int,
                               staging: URL, attempt: Int, hardware: Bool,
                               progress: @escaping @Sendable (Progress) -> Void) async throws -> Int {
        let scratch = staging.deletingLastPathComponent()
        let reader = try AVAssetReader(asset: asset)
        let writer = try AVAssetWriter(outputURL: staging, fileType: .mp4)
        writer.shouldOptimizeForNetworkUse = true
        let size = plan.size
        let videoRate = plan.videoRate
        let audioRate = plan.audioRate
        let duration = plan.duration
        let fps = plan.fps
        var settings: [String: Any] = [
            AVVideoCodecKey: preset.codec,
            AVVideoWidthKey: Int(size.width),
            AVVideoHeightKey: Int(size.height),
            AVVideoScalingModeKey: AVVideoScalingModeResizeAspect,
            AVVideoCompressionPropertiesKey: [
                AVVideoAverageBitRateKey: videoRate,
                AVVideoExpectedSourceFrameRateKey: max(1, Int(fps.rounded())),
                AVVideoMaxKeyFrameIntervalDurationKey: 5.0,
                AVVideoAllowFrameReorderingKey: true,
            ] as [String: Any],
        ]
        if hardware {
            settings[AVVideoEncoderSpecificationKey] = [
                kVTVideoEncoderSpecification_RequireHardwareAcceleratedVideoEncoder as String: true
            ]
        }
        guard writer.canApply(outputSettings: settings, forMediaType: .video) else { throw OptimizationError.encode }
        let videoRead = AVAssetReaderTrackOutput(track: track, outputSettings: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange
        ])
        let videoWrite = AVAssetWriterInput(mediaType: .video, outputSettings: settings)
        videoWrite.transform = displayTransform(transform, from: naturalSize, to: size)
        var streams = [try Stream(reader, writer, videoRead, videoWrite)]

        if !audio.isEmpty {
            let soundRead = AVAssetReaderAudioMixOutput(audioTracks: audio, audioSettings: [
                AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: 48_000,
                AVNumberOfChannelsKey: 2, AVLinearPCMBitDepthKey: 16, AVLinearPCMIsFloatKey: false,
                AVLinearPCMIsNonInterleaved: false, AVLinearPCMIsBigEndianKey: false,
            ])
            let soundWrite = AVAssetWriterInput(mediaType: .audio, outputSettings: [
                AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 48_000,
                AVNumberOfChannelsKey: 2, AVEncoderBitRateKey: audioRate,
            ])
            streams.append(try Stream(reader, writer, soundRead, soundWrite))
        }
        try Task.checkCancellation()
        defer {
            if reader.status == .reading { reader.cancelReading() }
            if writer.status == .writing { writer.cancelWriting() }
        }
        guard reader.startReading() else { throw reader.error ?? OptimizationError.unreadable }
        guard writer.startWriting() else { throw writer.error ?? OptimizationError.output }
        writer.startSession(atSourceTime: .zero)

        // One worker owns both pipelines. Give each ready track a turn so the writer
        // can interleave audio and video without either blocking the other.
        let bitsPerSecond = videoRate + (audio.isEmpty ? 0 : audioRate)
        var estimatedRatio = min(1, duration * Double(bitsPerSecond) / (8 * Double(bytes)))
        var last = -1
        while streams.contains(where: { !$0.didFinish }) {
            try Task.checkCancellation()
            guard writer.status == .writing else { throw writer.error ?? OptimizationError.encode }
            guard reader.status != .failed else { throw reader.error ?? OptimizationError.unreadable }
            var advanced = false
            for i in streams.indices where !streams[i].didFinish && streams[i].input.isReadyForMoreMediaData {
                advanced = true
                let time = try autoreleasepool { try streams[i].transfer() }
                if i == 0, let time, time.isFinite {
                    let fraction = min(0.99, max(0, time / duration))
                    let percent = Int(fraction * 100)
                    if percent > last {
                        if percent >= 10, percent / 5 != last / 5 {
                            let written = writtenBytes(in: scratch)
                            if written > 0 {
                                let estimate = min(1, Double(written) / (Double(bytes) * fraction))
                                estimatedRatio += 0.5 * (estimate - estimatedRatio)
                            }
                        }
                        last = percent
                        progress(Progress(fraction: fraction, remainingRatio: 1 - fraction * (1 - estimatedRatio), attempt: attempt))
                    }
                }
            }
            if !advanced { try await Task.sleep(for: .milliseconds(2)) }
        }
        guard reader.status == .completed else { throw reader.error ?? OptimizationError.unreadable }
        try Task.checkCancellation()
        await writer.finishWriting()
        guard writer.status == .completed else { throw writer.error ?? OptimizationError.output }
        let length = try staging.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
        guard length > 0 else { throw OptimizationError.output }
        try Task.checkCancellation()
        return length
    }

    // Translation is in display coordinates. For portrait recordings the
    // encoded height maps to the horizontal axis, including any pixel rounding.
    static func displayTransform(_ original: CGAffineTransform, from source: CGSize, to target: CGSize) -> CGAffineTransform {
        let oldBounds = CGRect(origin: .zero, size: source).applying(original)
        let newBounds = CGRect(origin: .zero, size: target).applying(original)
        guard oldBounds.width > 0, oldBounds.height > 0 else { return original }
        var adjusted = original
        adjusted.tx *= newBounds.width / oldBounds.width
        adjusted.ty *= newBounds.height / oldBounds.height
        return adjusted
    }

    private struct Stream {
        let output: AVAssetReaderOutput
        let input: AVAssetWriterInput
        var didFinish = false

        init(_ reader: AVAssetReader, _ writer: AVAssetWriter,
             _ output: AVAssetReaderOutput, _ input: AVAssetWriterInput) throws {
            guard reader.canAdd(output), writer.canAdd(input) else { throw OptimizationError.encode }
            self.output = output
            self.input = input
            output.alwaysCopiesSampleData = false
            reader.add(output)
            writer.add(input)
        }

        mutating func transfer() throws -> Double? {
            guard let sample = output.copyNextSampleBuffer() else {
                input.markAsFinished()
                didFinish = true
                return nil
            }
            guard input.append(sample) else { throw OptimizationError.encode }
            return sample.presentationTimeStamp.seconds
        }
    }

    // Use an exclusive rename in the source folder. A concurrent save can never
    // replace an existing movie, even if the name is taken during compression.
    static func publish(_ staging: URL, nextTo source: URL) throws -> URL {
        let folder = source.deletingLastPathComponent()
        var stem = source.deletingPathExtension().lastPathComponent
        while stem.utf8.count > 222 { stem.removeLast() }
        var copy = 1
        while true {
            let suffix = copy == 1 ? "" : " \(copy)"
            let url = folder.appendingPathComponent("\(stem)-optimized\(suffix).mp4")
            let issue = staging.withUnsafeFileSystemRepresentation { from in
                url.withUnsafeFileSystemRepresentation { to -> Int32 in
                    guard let from, let to else { return EINVAL }
                    return renamex_np(from, to, UInt32(RENAME_EXCL)) == 0 ? 0 : errno
                }
            }
            if issue == 0 { return url }
            guard issue == EEXIST else { throw NSError(domain: NSPOSIXErrorDomain, code: Int(issue)) }
            copy += 1
        }
    }
}
