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
        report("Color preview and adjustable exposure")
        let dark = root.appendingPathComponent("dark.jpg")
        let bright = root.appendingPathComponent("bright.jpg")
        let baseline = root.appendingPathComponent("before.jpg")
        let low = LoomRenderer(grade: LoomGrade(exposure: -1))
        let high = LoomRenderer(grade: LoomGrade(exposure: 1))
        try low.preview(image, original: false, video: true, output: dark)
        try high.preview(image, original: false, video: true, output: bright)
        try high.preview(image, original: true, video: true, output: baseline)
        func green(_ url: URL) -> Int {
            let frame = CIImage(contentsOf: url)!
            precondition(frame.extent.size == CGSize(width: 960, height: 720))
            var pixel = [UInt8](repeating: 0, count: 4)
            pixel.withUnsafeMutableBytes { raw in
                CIContext().render(frame, toBitmap: raw.baseAddress!, rowBytes: 4,
                    bounds: CGRect(x: 300, y: 300, width: 1, height: 1),
                    format: .RGBA8, colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!)
            }
            return Int(pixel[1])
        }
        precondition(green(dark) < green(baseline) && green(baseline) < green(bright))
        precondition(LoomRenderer.videoSize(bounds.size, large: true) == CGSize(width: 3200, height: 2400))
        precondition(LoomRenderer.videoSize(bounds.size) == bounds.size)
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
        report("Checking 16 kHz mono AAC passthrough")
        let withSound = root.appendingPathComponent("audio-input.mp4")
        let processed = root.appendingPathComponent("audio-output.mp4")
        try addAudio(video, withSound)
        try LoomRenderer().video(withSound, processed, stabilize: false, large: true) { _ in }
        let beforeAudio = try audioPackets(withSound)
        let afterAudio = try audioPackets(processed)
        precondition(beforeAudio.count > 4)
        precondition(afterAudio.count > 4)
        // MP4 muxers may trim AAC padding at either end. Compare interior data.
        let middle = beforeAudio[beforeAudio.count/2]
        precondition(afterAudio.contains { $0.0 == middle.0 && abs($0.1-middle.1) < 0.003 })
        print("Photo, color, cancellation, translation, scale, VFR, audio and both video modes passed")
    }

    static func addAudio(_ input: URL, _ output: URL) throws {
        let url = output.deletingLastPathComponent().appendingPathComponent("tone.m4a")
        do {
            let file = try AVAudioFile(forWriting: url, settings: [
                AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 16000,
                AVNumberOfChannelsKey: 1, AVEncoderBitRateKey: 64000
            ])
            let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: 9600)!
            buffer.frameLength = 9600
            for i in 0..<9600 { buffer.floatChannelData![0][i] = Float(sin(Double(i)*0.16)*0.1) }
            try file.write(from: buffer)
        }
        let mix = AVMutableComposition()
        for (src, kind) in [(input, AVMediaType.video), (url, AVMediaType.audio)] {
            let asset = AVURLAsset(url: src)
            let destination = mix.addMutableTrack(withMediaType: kind, preferredTrackID: kCMPersistentTrackID_Invalid)!
            let track = asset.tracks(withMediaType: kind)[0]
            try destination.insertTimeRange(track.timeRange, of: track, at: .zero)
        }
        let session = AVAssetExportSession(asset: mix, presetName: AVAssetExportPresetPassthrough)!
        session.outputURL = output
        session.outputFileType = .mp4
        let done = DispatchSemaphore(value: 0)
        session.exportAsynchronously { done.signal() }
        precondition(done.wait(timeout: .now()+30) == .success && session.status == .completed)
    }

    static func audioPackets(_ url: URL) throws -> [(Data,Double)] {
        let asset = AVURLAsset(url: url)
        let reader = try AVAssetReader(asset: asset)
        let track = asset.tracks(withMediaType: .audio)[0]
        let stream = CMAudioFormatDescriptionGetStreamBasicDescription(track.formatDescriptions[0] as! CMFormatDescription)!.pointee
        precondition(stream.mSampleRate == 16000 && stream.mChannelsPerFrame == 1)
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: nil)
        reader.add(output)
        precondition(reader.startReading())
        var packets = [(Data,Double)]()
        while let sample = output.copyNextSampleBuffer() {
            guard let block = CMSampleBufferGetDataBuffer(sample) else { continue }
            var start = 0
            for index in 0..<CMSampleBufferGetNumSamples(sample) {
                let count = CMSampleBufferGetSampleSize(sample, at: index)
                if count == 0 { continue }
                var bytes = Data(count: count)
                let status = bytes.withUnsafeMutableBytes { raw in
                    CMBlockBufferCopyDataBytes(block, atOffset: start, dataLength: count, destination: raw.baseAddress!)
                }
                precondition(status == noErr)
                var timing = CMSampleTimingInfo()
                precondition(CMSampleBufferGetSampleTimingInfo(sample, at: index, timingInfoOut: &timing) == noErr)
                packets.append((bytes, timing.presentationTimeStamp.seconds))
                start += count
            }
        }
        precondition(reader.status == .completed)
        return packets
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
