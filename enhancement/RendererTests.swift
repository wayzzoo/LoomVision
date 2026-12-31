import AVFoundation
import CoreImage
import Foundation

@main
struct RendererTests {
    static func report(_ message: String) {
        FileHandle.standardError.write(Data((message + "\n").utf8))
    }

    static func precondition(_ result: Bool, line: Int = #line) {
        if !result {
            report("FAILED RendererTests.swift:\(line)")
            exit(1)
        }
    }

    static func main() throws {
        report("Starting photo tests")
        let files = FileManager.default
        let root = files.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try files.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? files.removeItem(at: root) }
        let input = root.appendingPathComponent("source.jpg")
        let output = root.appendingPathComponent("copy.jpg")
        let bounds = CGRect(x: 0, y: 0, width: 1600, height: 1200)
        let image = CIImage(color: CIColor(red: 0.6, green: 0.4, blue: 0.2)).cropped(to: bounds)
        try CIContext().writeJPEGRepresentation(of: image, to: input, colorSpace: CGColorSpaceCreateDeviceRGB())
        let original = try Data(contentsOf: input)
        try LoomRenderer().photo(input, output)
        let unchanged = try Data(contentsOf: input)
        precondition(original == unchanged)
        precondition(CIImage(contentsOf: output)?.extent.size == CGSize(width: 3200, height: 2400))
        precondition(LoomRenderer.videoSize(CGSize(width: 848, height: 624)) == CGSize(width: 1468, height: 1080))
        precondition(LoomRenderer.videoSize(CGSize(width: 624, height: 848)) == CGSize(width: 1080, height: 1468))
        let cancelled = LoomRenderer()
        cancelled.cancel()
        do {
            try cancelled.photo(input, root.appendingPathComponent("cancelled.jpg"))
            fatalError("cancelled photo was rendered")
        } catch { precondition(cancelled.cancelled) }

        report("Testing translation")
        let first = frame(0)
        precondition(LoomRenderer.translation(first, frame(8)) == CGPoint(x: 8, y: 0))
        let video = root.appendingPathComponent("source.mp4")
        report("Writing VFR source")
        try makeClip(video)
        let sourceTimes = try timestamps(video)
        report("Source timestamps: \(sourceTimes)")
        precondition(sourceTimes.count == 12)
        for i in 0..<12 {
            let expected = Double((i / 2) * 3 + i % 2) / 30
            precondition(abs(sourceTimes[i] - expected) < 0.003)
        }
        for stabilize in [true, false] {
            let result = root.appendingPathComponent("output-\(stabilize).mp4")
            var updates = [Int]()
            report("Export stabilize=\(stabilize)")
            do {
                try LoomRenderer().video(video, result, stabilize: stabilize) { updates.append($0) }
            } catch {
                report("Export failed: \(error), progress \(updates)")
                throw error
            }
            let times = try timestamps(result)
            report("Result timestamps: \(times)")
            precondition(!updates.isEmpty && updates == updates.sorted())
            precondition(times.count == sourceTimes.count)
            for (a,b) in zip(sourceTimes,times) { precondition(abs(a-b) < 0.003) }
            let track = AVURLAsset(url: result).tracks(withMediaType: .video).first
            precondition(track?.naturalSize == CGSize(width: 640, height: 480))
        }
        print("Photo, cancellation, translation, scale, VFR and both video modes passed")
    }

    static func frame(_ shift: Int) -> CVPixelBuffer {
        var pixel: CVPixelBuffer?
        let attrs = [kCVPixelBufferIOSurfacePropertiesKey as String: [:] as [String: Any]]
        let status = CVPixelBufferCreate(nil, 320, 240, kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange,
                                         attrs as CFDictionary, &pixel)
        precondition(status == kCVReturnSuccess)
        let buffer = pixel!
        CVPixelBufferLockBaseAddress(buffer, [])
        defer { CVPixelBufferUnlockBaseAddress(buffer, []) }
        let luma = CVPixelBufferGetBaseAddressOfPlane(buffer, 0)!.assumingMemoryBound(to: UInt8.self)
        let pitch = CVPixelBufferGetBytesPerRowOfPlane(buffer, 0)
        for y in 0..<240 {
            for x in 0..<320 {
                let i = x-shift+100
                luma[y*pitch+x] = UInt8(30 + ((i*17 + y*13 + i*y) % 187))
            }
        }
        memset(CVPixelBufferGetBaseAddressOfPlane(buffer, 1)!, 128, CVPixelBufferGetBytesPerRowOfPlane(buffer, 1)*120)
        return buffer
    }

    static func makeClip(_ url: URL) throws {
        let writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
        let sink = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: 320, AVVideoHeightKey: 240,
            AVVideoCompressionPropertiesKey: [AVVideoAllowFrameReorderingKey: false]
        ])
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: sink, sourcePixelBufferAttributes: nil)
        writer.add(sink)
        precondition(writer.startWriting())
        writer.startSession(atSourceTime: .zero)
        var tick: Int64 = 0
        for i in 0..<12 {
            let deadline = Date().addingTimeInterval(10)
            while !sink.isReadyForMoreMediaData {
                precondition(Date() < deadline && writer.status == .writing)
                Thread.sleep(forTimeInterval: 0.005)
            }
            precondition(adaptor.append(frame((i%3)*8), withPresentationTime: CMTime(value: tick, timescale: 30)))
            tick += i.isMultiple(of: 2) ? 1 : 2
        }
        sink.markAsFinished()
        writer.endSession(atSourceTime: CMTime(value: tick, timescale: 30))
        let done = DispatchSemaphore(value: 0)
        writer.finishWriting { done.signal() }
        precondition(done.wait(timeout: .now()+30) == .success && writer.status == .completed)
    }

    static func timestamps(_ url: URL) throws -> [Double] {
        let asset = AVURLAsset(url: url)
        let reader = try AVAssetReader(asset: asset)
        // Compressed streams can include non-display samples and timestamp markers.
        // Compare actual decoded images in presentation order, like the renderer.
        let output = AVAssetReaderTrackOutput(track: asset.tracks(withMediaType: .video)[0], outputSettings: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange
        ])
        reader.add(output)
        precondition(reader.startReading())
        var times = [Double]()
        while let sample = output.copyNextSampleBuffer() {
            precondition(CMSampleBufferGetImageBuffer(sample) != nil)
            let pts = CMSampleBufferGetPresentationTimeStamp(sample).seconds
            precondition(pts.isFinite)
            times.append(pts)
        }
        precondition(reader.status == .completed)
        return times
    }
}
