import AVFoundation
import CoreImage
import ImageIO
import Foundation

/// One job per file. Run on a worker queue; only cancellation crosses threads.
final class LoomRenderer {
    enum Failure: Error { case invalidInput, encoder, cancelled, stalled }
    private let context = CIContext(options: [.cacheIntermediates: false])
    private let lock = NSLock()
    private var stopped = false
    var cancelled: Bool {
        lock.lock()
        defer { lock.unlock() }
        return stopped
    }
    func cancel() {
        lock.lock()
        stopped = true
        lock.unlock()
    }

    // Keep aspect ratio to the nearest even pixel required by H.264.
    static func videoSize(_ size: CGSize) -> CGSize {
        let scale = max(1, min(2, 1080 / min(size.width, size.height), 1920 / max(size.width, size.height)))
        return CGSize(width: (size.width * scale / 2).rounded() * 2,
                      height: (size.height * scale / 2).rounded() * 2)
    }

    private func enhance(_ image: CIImage, to size: CGSize, video: Bool) -> CIImage {
        let bounds = CGRect(origin: .zero, size: size)
        let sx = size.width / image.extent.width, sy = size.height / image.extent.height
        let clean = image.clampedToExtent().applyingFilter("CINoiseReduction", parameters: [
            "inputNoiseLevel": video ? 0.016 : 0.023, "inputSharpness": 0.25
        ])
        let scaled = clean.applyingFilter("CILanczosScaleTransform", parameters: [
            "inputScale": sy, "inputAspectRatio": sx / sy
        ])
        return scaled.applyingFilter("CIUnsharpMask", parameters: [
            "inputRadius": 1.4, "inputIntensity": video ? 0.24 : 0.32
        ]).cropped(to: bounds)
    }

    func photo(_ input: URL, _ output: URL) throws {
        guard !cancelled, let image = CIImage(contentsOf: input, options: [.applyOrientationProperty: true]),
              !image.extent.isEmpty, image.extent.width * image.extent.height <= 24_000_000,
              let space = CGColorSpace(name: CGColorSpace.sRGB) else { throw Failure.invalidInput }
        let extent = image.extent
        let scale: CGFloat = max(1, min(2, 4096 / max(extent.width, extent.height)))
        let size = CGSize(width: (extent.width * scale).rounded(), height: (extent.height * scale).rounded())
        let normalized = image.transformed(by: CGAffineTransform(translationX: -extent.minX, y: -extent.minY))
        let quality = CIImageRepresentationOption(rawValue: kCGImageDestinationLossyCompressionQuality as String)
        try context.writeJPEGRepresentation(of: enhance(normalized, to: size, video: false),
            to: output, colorSpace: space, options: [quality: 0.96])
    }

    // Estimate translation from the decoded luma planes, before sharpening. Ignore
    // outliers (moving subjects), featureless frames and cuts. Coordinates here
    // are top-down, so invert the vertical component when moving a CIImage.
    static func translation(_ old: CVPixelBuffer, _ new: CVPixelBuffer) -> CGPoint? {
        let w = CVPixelBufferGetWidth(new), h = CVPixelBufferGetHeight(new)
        guard w >= 160, h >= 160, CVPixelBufferGetWidth(old) == w, CVPixelBufferGetHeight(old) == h,
              CVPixelBufferGetPlaneCount(old) == 2, CVPixelBufferGetPlaneCount(new) == 2,
              CVPixelBufferLockBaseAddress(old, .readOnly) == kCVReturnSuccess else { return nil }
        defer { CVPixelBufferUnlockBaseAddress(old, .readOnly) }
        guard CVPixelBufferLockBaseAddress(new, .readOnly) == kCVReturnSuccess else { return nil }
        defer { CVPixelBufferUnlockBaseAddress(new, .readOnly) }
        guard let a = CVPixelBufferGetBaseAddressOfPlane(old, 0)?.assumingMemoryBound(to: UInt8.self),
              let b = CVPixelBufferGetBaseAddressOfPlane(new, 0)?.assumingMemoryBound(to: UInt8.self) else { return nil }
        let sa = CVPixelBufferGetBytesPerRowOfPlane(old, 0), sb = CVPixelBufferGetBytesPerRowOfPlane(new, 0)
        var points = [(Int, Int)]()
        for y in stride(from: 48, to: h-48, by: max(8, h/15)) {
            for x in stride(from: 48, to: w-48, by: max(8, w/20)) {
                let i = y*sa+x, v = Int(a[i])
                if abs(v-Int(a[i+4])) + abs(v-Int(a[i+4*sa])) > 14 {
                    points.append((y*sb+x, v))
                }
            }
        }
        guard points.count >= 16 else { return nil }
        func cost(_ dx: Int, _ dy: Int) -> Int {
            let offset = dy*sb+dx
            var sum = 0
            for (p,v) in points { sum += min(40, abs(v-Int(b[p+offset]))) }
            return sum
        }
        let initial = cost(0,0)
        var best = initial, bx = 0, by = 0
        for step in [8,4,2,1] {
            let radius = step == 8 ? 32 : step*2
            let cx = bx, cy = by
            for dy in stride(from: cy-radius, through: cy+radius, by: step) {
                for dx in stride(from: cx-radius, through: cx+radius, by: step) {
                    let score = cost(dx,dy)
                    if score < best { best = score; bx = dx; by = dy }
                }
            }
        }
        guard best < 17*points.count else { return nil }
        if initial-best < max(initial/10, points.count) { return .zero }
        return CGPoint(x: bx, y: -by)
    }

    private var previous: CVPixelBuffer?
    private var lastTime: CMTime = .invalid
    private var offset = CGPoint.zero

    private func frame(_ pixels: CVPixelBuffer, time: CMTime, stabilize: Bool, size: CGSize) -> CIImage {
        var image = CIImage(cvPixelBuffer: pixels)
        let rect = image.extent
        let dt = CMTimeSubtract(time, lastTime).seconds
        if let old = previous, dt > 0, dt < 0.13, let shift = Self.translation(old, pixels) {
            let aligned = CIImage(cvPixelBuffer: old).clampedToExtent()
                .transformed(by: CGAffineTransform(translationX: shift.x, y: shift.y))
            // Black selects current frame on movement, white admits up to 36% history.
            let delta = image.applyingFilter("CIDifferenceBlendMode", parameters: [kCIInputBackgroundImageKey: aligned])
            let v = CIVector(x: -3, y: -5, z: -2, w: 0)
            let mask = delta.applyingFilter("CIColorMatrix", parameters: [
                "inputRVector": v, "inputGVector": v, "inputBVector": v,
                "inputBiasVector": CIVector(x: 0.46, y: 0.46, z: 0.46, w: 0)
            ]).applyingFilter("CIColorClamp", parameters: [
                "inputMaxComponents": CIVector(x: 0.36, y: 0.36, z: 0.36, w: 1)
            ])
            image = aligned.applyingFilter("CIBlendWithMask", parameters: [
                kCIInputBackgroundImageKey: image, kCIInputMaskImageKey: mask
            ]).cropped(to: rect)
            let decay = CGFloat(exp(-dt / 0.13))
            func correction(_ prior: CGFloat, _ movement: CGFloat, _ length: CGFloat) -> CGFloat {
                let limit = length * 0.04
                return min(limit, max(-limit, (prior-movement)*decay))
            }
            offset.x = correction(offset.x, shift.x, rect.width)
            offset.y = correction(offset.y, shift.y, rect.height)
        } else {
            offset = .zero
        }
        previous = pixels
        lastTime = time
        if stabilize {
            let crop = rect.insetBy(dx: rect.width*0.045, dy: rect.height*0.045)
            let move = CGAffineTransform(translationX: offset.x-crop.minX, y: offset.y-crop.minY)
            image = image.transformed(by: move).cropped(to: CGRect(origin: .zero, size: crop.size))
        }
        return enhance(image, to: size, video: true)
    }

    func video(_ input: URL, _ output: URL, stabilize: Bool, progress: (Int) -> Void) throws {
        let asset = AVURLAsset(url: input)
        guard !cancelled, let track = asset.tracks(withMediaType: .video).first,
              track.naturalSize.width > 0, track.naturalSize.height > 0,
              max(track.naturalSize.width,track.naturalSize.height) <= 3840,
              asset.duration.seconds.isFinite, asset.duration.seconds > 0 else { throw Failure.invalidInput }
        let size = Self.videoSize(track.naturalSize)
        let reader = try AVAssetReader(asset: asset)
        let writer = try AVAssetWriter(outputURL: output, fileType: .mp4)
        let source = AVAssetReaderTrackOutput(track: track, outputSettings: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange
        ])
        let sink = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: Int(size.width),
            AVVideoHeightKey: Int(size.height), AVVideoCompressionPropertiesKey: [
                AVVideoAverageBitRateKey: 10_000_000, AVVideoAllowFrameReorderingKey: false
            ]
        ])
        let t = track.preferredTransform
        let box = CGRect(origin: .zero, size: size).applying(t)
        sink.transform = CGAffineTransform(a: t.a,b: t.b,c: t.c,d: t.d,tx: t.tx-box.minX,ty: t.ty-box.minY)
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: sink, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: Int(size.width), kCVPixelBufferHeightKey as String: Int(size.height),
            kCVPixelBufferIOSurfacePropertiesKey as String: [:] as [String: Any]
        ])
        guard reader.canAdd(source), writer.canAdd(sink) else { throw Failure.encoder }
        reader.add(source)
        writer.add(sink)
        var audio: (AVAssetReaderTrackOutput, AVAssetWriterInput)?
        if let track = asset.tracks(withMediaType: .audio).first {
            // Decode once to PCM for portable MP4/AAC output, including MOV input.
            let src = AVAssetReaderTrackOutput(track: track, outputSettings: [
                AVFormatIDKey: kAudioFormatLinearPCM, AVLinearPCMBitDepthKey: 16,
                AVLinearPCMIsFloatKey: false, AVLinearPCMIsNonInterleaved: false
            ])
            let dst = AVAssetWriterInput(mediaType: .audio, outputSettings: [
                AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 44100,
                AVNumberOfChannelsKey: 2, AVEncoderBitRateKey: 128000
            ])
            guard reader.canAdd(src), writer.canAdd(dst) else { throw Failure.encoder }
            reader.add(src)
            writer.add(dst)
            audio = (src,dst)
        }
        defer {
            previous = nil
            if reader.status == .reading { reader.cancelReading() }
            if writer.status == .writing { writer.cancelWriting() }
        }
        guard writer.startWriting(), reader.startReading() else { throw Failure.encoder }
        writer.startSession(atSourceTime: .zero)
        let duration = asset.duration
        var videoDone = false, audioDone = audio == nil, percent = -1
        var lastWork = ProcessInfo.processInfo.systemUptime
        while !videoDone || !audioDone {
            if cancelled { throw Failure.cancelled }
            guard writer.status == .writing, reader.status != .failed else { throw Failure.encoder }
            var worked = false
            if !videoDone && sink.isReadyForMoreMediaData {
                try autoreleasepool {
                    guard let sample = source.copyNextSampleBuffer() else {
                        videoDone = true
                        sink.markAsFinished()
                        return
                    }
                    let pts = CMSampleBufferGetPresentationTimeStamp(sample)
                    guard let pixels = CMSampleBufferGetImageBuffer(sample), let pool = adaptor.pixelBufferPool,
                          pts.isNumeric, !lastTime.isValid || pts > lastTime else { throw Failure.invalidInput }
                    var target: CVPixelBuffer?
                    guard CVPixelBufferPoolCreatePixelBuffer(nil, pool, &target) == kCVReturnSuccess,
                          let buffer = target else { throw Failure.encoder }
                    let result = frame(pixels, time: pts, stabilize: stabilize, size: size)
                    context.render(result, to: buffer)
                    guard adaptor.append(buffer, withPresentationTime: pts) else { throw Failure.encoder }
                    let now = min(99, Int(100 * pts.seconds / duration.seconds))
                    if now > percent { percent = now; progress(now) }
                }
                worked = true
            }
            if !audioDone, let (src,dst) = audio, dst.isReadyForMoreMediaData {
                try autoreleasepool {
                    if let sample = src.copyNextSampleBuffer() {
                        guard dst.append(sample) else { throw Failure.encoder }
                    } else {
                        audioDone = true
                        dst.markAsFinished()
                    }
                }
                worked = true
            }
            if worked { lastWork = ProcessInfo.processInfo.systemUptime }
            else {
                if ProcessInfo.processInfo.systemUptime - lastWork > 30 { throw Failure.stalled }
                Thread.sleep(forTimeInterval: 0.005)
            }
        }
        guard reader.status == .completed, lastTime.isValid else { throw Failure.invalidInput }
        writer.endSession(atSourceTime: duration)
        let done = DispatchSemaphore(value: 0)
        writer.finishWriting { done.signal() }
        guard done.wait(timeout: .now()+60) == .success, writer.status == .completed else { throw Failure.encoder }
        let check = AVURLAsset(url: output)
        guard !check.tracks(withMediaType: .video).isEmpty,
              audio == nil || !check.tracks(withMediaType: .audio).isEmpty,
              abs(check.duration.seconds-duration.seconds) < 0.15 else { throw Failure.encoder }
    }
}
