import AVFoundation
import Foundation
import Testing
#if SWIFT_PACKAGE
@testable import VideoOptimizerCore
#endif

@Suite(.serialized)
struct OptimizerTests {
    @Test func sizing() {
        #expect(Preset.smallest.dimensions(for: CGSize(width: 3840, height: 2160)) == CGSize(width: 1920, height: 1080))
        #expect(Preset.smallest.dimensions(for: CGSize(width: 2160, height: 3840)) == CGSize(width: 1080, height: 1920))
        #expect(Preset.smallest.dimensions(for: CGSize(width: 640, height: 360)) == CGSize(width: 640, height: 360))
        #expect(Preset.smallest.dimensions(for: CGSize(width: 2048, height: 2048)) == CGSize(width: 1080, height: 1080))
        #expect(Preset.balanced.dimensions(for: CGSize(width: 3840, height: 2160)) == CGSize(width: 3840, height: 2160))
    }

    @Test func rotatedVideoUsesRoundedDisplayWidth() {
        let rotation = CGAffineTransform(a: 0, b: 1, c: -1, d: 0, tx: 1440, ty: 0)
        let resized = Optimizer.displayTransform(rotation, from: CGSize(width: 2560, height: 1440),
                                                 to: CGSize(width: 2146, height: 1208))
        #expect(resized.tx == 1208)
        #expect(resized.ty == 0)
    }

    @Test func sizeLabels() {
        let url = URL(fileURLWithPath: "/test.mp4")
        #expect(Optimization(output: url, originalBytes: 9_400_000, finalBytes: 686_000).headline == "92 % smaller")
        #expect(Optimization(output: url, originalBytes: 100, finalBytes: 150).headline == "50 % larger")
        #expect(Optimization(output: url, originalBytes: 100, finalBytes: 100).headline == "About the same size")
    }

    @Test func noOverwriting() throws {
        let folder = try temporaryFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let original = folder.appendingPathComponent("夏の旅行 01.mov")
        let stage = folder.appendingPathComponent("in-progress.mp4")
        let existing = folder.appendingPathComponent("夏の旅行 01-optimized.mp4")
        try Data([1]).write(to: original)
        try Data([2]).write(to: existing)
        try Data([3]).write(to: stage)
        let next = try Optimizer.publish(stage, nextTo: original)
        #expect(next.lastPathComponent == "夏の旅行 01-optimized 2.mp4")
        #expect(try Data(contentsOf: original) == Data([1]))
        #expect(try Data(contentsOf: existing) == Data([2]))
        #expect(try Data(contentsOf: next) == Data([3]))
    }

    @Test func rejectsInvalidFiles() async throws {
        let folder = try temporaryFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let input = folder.appendingPathComponent("Broken.mov")
        try Data("not a movie".utf8).write(to: input)
        await #expect(throws: (any Error).self) {
            _ = try await Optimizer.compress(input, preset: .balanced) { _ in }
        }
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path) == ["Broken.mov"])
    }

    @Test(arguments: Preset.allCases)
    func roundTrip(_ preset: Preset) async throws {
        let folder = try temporaryFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let input = folder.appendingPathComponent("Portrait.mov")
        try await Fixture.makeMovie(at: input)
        let bytes = try Data(contentsOf: input)
        let result = try await Optimizer.compress(input, preset: preset) { _ in }
        #expect(try Data(contentsOf: input) == bytes)
        #expect(result.output.lastPathComponent == "Portrait-optimized.mp4")
        #expect(result.finalBytes > 0)
        let asset = AVURLAsset(url: result.output)
        let videos = try await asset.loadTracks(withMediaType: .video)
        let video = try #require(videos.first)
        let (size, transform, formats) = try await video.load(.naturalSize, .preferredTransform, .formatDescriptions)
        let expected = preset == .smallest ? CGSize(width: 1920, height: 1080) : CGSize(width: 2560, height: 1440)
        #expect(size == expected)
        #expect(transform.b == 1 && transform.c == -1)
        #expect(transform.tx == expected.height)
        let format = try #require(formats.first)
        let codec = preset == .compatible ? kCMVideoCodecType_H264 : kCMVideoCodecType_HEVC
        #expect(CMFormatDescriptionGetMediaSubType(format) == codec)
        let duration = try await asset.load(.duration)
        #expect(abs(duration.seconds - 1) < 0.05)
        let silent = try await asset.loadTracks(withMediaType: .audio).isEmpty
        #expect(silent)
        let image = await Optimizer.poster(for: result.output)
        #expect((image?.height ?? 0) > (image?.width ?? 0))
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path).count == 2)
    }

    @Test func cancelDuringEncode() async throws {
        let folder = try temporaryFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let input = folder.appendingPathComponent("Cancel.mov")
        try await Fixture.makeMovie(at: input)
        let job = Task {
            try await Optimizer.compress(input, preset: .balanced) { progress in
                if progress.fraction > 0.1 { withUnsafeCurrentTask { $0?.cancel() } }
            }
        }
        await #expect(throws: CancellationError.self) { _ = try await job.value }
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path) == ["Cancel.mov"])
    }

    @Test func ratesAccountForSoundAndDuration() throws {
        let size = CGSize(width: 3840, height: 2160)
        let cap = try EncodingPlan(preset: .balanced, dimensions: size, fps: 30, sourceRate: 60_000_000,
                                   duration: 120, hasAudio: true, limit: 10_000_000)
        #expect((cap.videoRate + cap.audioRate) * 120 < 10_000_000 * 8)
        #expect(cap.size.width < size.width)
        #expect(cap.size.height < size.height)
        #expect(cap.audioRate >= 64_000)
        var retry = cap
        try retry.tighten(limit: 10_000_000, measured: 11_000_000, attempt: 0)
        #expect(retry.videoRate < cap.videoRate)
        #expect(retry.size.width < cap.size.width)
    }

    @Test func measuredSizeMustFit() async throws {
        let folder = try temporaryFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let input = folder.appendingPathComponent("Limit.mov")
        try await Fixture.makeMovie(at: input)
        let limit: Int64 = 80_000
        let output = try await Optimizer.compress(input, preset: .balanced, maxBytes: limit) { _ in }
        #expect(output.finalBytes <= limit)
        #expect(output.finalBytes < output.originalBytes)
        let size = try Data(contentsOf: output.output).count
        #expect(size == output.finalBytes)
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path).count == 2)
    }

    @Test func impossibleLimitLeavesOnlyOriginal() async throws {
        let folder = try temporaryFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let input = folder.appendingPathComponent("Too long.mov")
        try await Fixture.makeMovie(at: input)
        await #expect(throws: OptimizationError.tooSmall) {
            _ = try await Optimizer.compress(input, preset: .smallest, maxBytes: 1000) { _ in }
        }
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path) == ["Too long.mov"])
    }

    @MainActor @Test func queueContinuesPastAnError() async throws {
        let folder = try temporaryFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let first = folder.appendingPathComponent("First.mov")
        let invalid = folder.appendingPathComponent("Damaged.mov")
        let last = folder.appendingPathComponent("Last.mov")
        try await Fixture.makeMovie(at: first)
        try Data([1, 2, 3]).write(to: invalid)
        try FileManager.default.copyItem(at: first, to: last)
        let batch = Session()
        #expect(batch.open([first, invalid]))
        #expect(batch.open([first, last]))
        try await waitForBatch(batch)
        #expect(batch.receipts.map(\.source) == [first, invalid, last])
        #expect(batch.successCount == 2)
        #expect(batch.current?.source == first)
        batch.select(1)
        #expect(batch.current?.issue != nil)
        batch.select(2)
        let output = try #require(batch.result?.output)
        batch.clear()
        #expect(batch.receipts.isEmpty)
        #expect(FileManager.default.fileExists(atPath: output.path))
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path).count == 5)
    }

    @MainActor @Test func stopDiscardsQueuedInputs() async throws {
        let folder = try temporaryFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let first = folder.appendingPathComponent("First.mov")
        let second = folder.appendingPathComponent("Second.mov")
        try await Fixture.makeMovie(at: first)
        try FileManager.default.copyItem(at: first, to: second)
        let batch = Session()
        #expect(batch.open([first, second]))
        batch.stop()
        try await waitForBatch(batch)
        #expect(batch.receipts.isEmpty)
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path).count == 2)
    }

    @MainActor private func waitForBatch(_ batch: Session) async throws {
        let deadline = ContinuousClock.now + .seconds(30)
        while batch.busy && ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(20)) }
        try #require(!batch.busy)
    }

    private func temporaryFolder() throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        return folder
    }
}
