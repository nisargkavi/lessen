import AVFoundation
import CoreGraphics
import Foundation

/// A silent, rotated camera-style movie. No sample downloads or user files are required.
enum Fixture {
    enum Failure: Error { case writing, buffer }

    static func makeMovie(at url: URL, frames: Int = 30) async throws {
        let width = 2560, height = 1440
        let writer = try AVAssetWriter(outputURL: url, fileType: .mov)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.proRes422LT, AVVideoWidthKey: width, AVVideoHeightKey: height,
        ])
        input.transform = CGAffineTransform(a: 0, b: 1, c: -1, d: 0, tx: CGFloat(height), ty: 0)
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: width, kCVPixelBufferHeightKey as String: height,
        ])
        writer.add(input)
        guard writer.startWriting() else { throw writer.error ?? Failure.writing }
        writer.startSession(atSourceTime: .zero)
        guard let pool = adaptor.pixelBufferPool else { throw Failure.buffer }
        for index in 0..<frames {
            while !input.isReadyForMoreMediaData {
                guard writer.status == .writing else { throw writer.error ?? Failure.writing }
                try await Task.sleep(for: .milliseconds(2))
            }
            var next: CVPixelBuffer?
            CVPixelBufferPoolCreatePixelBuffer(nil, pool, &next)
            guard let buffer = next else { throw Failure.buffer }
            try draw(buffer, index: index)
            guard adaptor.append(buffer, withPresentationTime: CMTime(value: Int64(index), timescale: 30))
            else { throw writer.error ?? Failure.writing }
        }
        input.markAsFinished()
        await writer.finishWriting()
        guard writer.status == .completed else { throw writer.error ?? Failure.writing }
    }

    private static func draw(_ buffer: CVPixelBuffer, index: Int) throws {
        CVPixelBufferLockBaseAddress(buffer, [])
        defer { CVPixelBufferUnlockBaseAddress(buffer, []) }
        guard let canvas = CGContext(data: CVPixelBufferGetBaseAddress(buffer),
            width: CVPixelBufferGetWidth(buffer), height: CVPixelBufferGetHeight(buffer),
            bitsPerComponent: 8, bytesPerRow: CVPixelBufferGetBytesPerRow(buffer),
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
        else { throw Failure.buffer }
        canvas.setFillColor(red: 0.1, green: 0.25, blue: 0.44, alpha: 1)
        canvas.fill(CGRect(x: 0, y: 0, width: 2560, height: 1440))
        canvas.setFillColor(red: 0.79, green: 0.95, blue: 0.9, alpha: 1)
        canvas.fillEllipse(in: CGRect(x: (index * 30) % 2300, y: 580, width: 280, height: 280))
    }
}
