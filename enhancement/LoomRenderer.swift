import AVFoundation
import CoreImage
import ImageIO
import Foundation

struct LoomGrade {
    var exposure: Float = 0
    var contrast: Float = 0.48
    var shadows: Float = 0.02
    var highlights: Float = -0.10
    var saturation: Float = 1.10
    var warmth: Float = 0.012
    var tint: Float = 0.018
    var detail: Float = 0.95
    var denoise: Float = 1
}

/// One job per file. Run on a worker queue; only cancellation crosses threads.
final class LoomRenderer {
    enum Failure: Error { case invalidInput, encoder, cancelled, stalled, filter }
    let grade: LoomGrade
    init(grade: LoomGrade = LoomGrade()) { self.grade = grade }
    // Keep signal thresholds in display-referred sRGB (not linear light).
    private let space = CGColorSpace(name: CGColorSpace.sRGB)!
    private lazy var context = CIContext(options: [.cacheIntermediates: false, .workingColorSpace: space])
    // Limit the luma correction to avoid outlining lamps and boosting sensor grain.
    static let detailKernel = CIColorKernel(source: """
        kernel vec4 loomDetail(__sample src, __sample fine, __sample mid, __sample broad,
                               vec4 light, vec4 color) {
            vec3 weights = vec3(0.2126, 0.7152, 0.0722);
            float y = dot(src.rgb, weights);
            float d = dot(src.rgb - fine.rgb, weights);
            float edge = sign(d) * max(0.0, abs(d) - 0.009);
            float detail = edge * 1.05 + dot(fine.rgb - mid.rgb, weights) * 0.55
                         + dot(mid.rgb - broad.rgb, weights) * 0.22;
            float v = y * light.x / (1.0 + y * (light.x - 1.0));
            float pivot = v * (1.0-v);
            float tone = v + light.y * pivot * (2.0*v-1.0);
            tone += 6.75 * pivot * (light.z * (1.0-v)*(1.0-v) + light.w * v*v);
            tone += clamp(detail * color.w, -0.075, 0.075);
            vec3 wb = vec3(color.y+color.z*0.5, -color.z, -color.y+color.z*0.5);
            vec3 rgb = vec3(tone) + color.x * (src.rgb - vec3(y)) + wb * (4.0*pivot);
            return vec4(clamp(rgb, 0.0, 1.0), src.a);
        }
        """)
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

    // Even output dimensions. Extra-large mode stays within 4K's pixel budget.
    static func videoSize(_ size: CGSize, large: Bool = false) -> CGSize {
        let short: CGFloat = large ? 2400 : 1080
        let long: CGFloat = large ? 3200 : 1920
        let scale = max(1, min(2, short / min(size.width, size.height), long / max(size.width, size.height)))
        return CGSize(width: (size.width * scale / 2).rounded() * 2,
                      height: (size.height * scale / 2).rounded() * 2)
    }

    private func enhance(_ image: CIImage, to size: CGSize, video: Bool, shift: CGPoint = .zero) -> CIImage {
        let bounds = CGRect(origin: .zero, size: size)
        let sx = size.width / image.extent.width, sy = size.height / image.extent.height
        let padded = image.clampedToExtent()
        let clean = grade.denoise == 0 ? padded : padded.applyingFilter("CINoiseReduction", parameters: [
            "inputNoiseLevel": (video ? 0.012 : 0.020) * Double(grade.denoise), "inputSharpness": 0.19
        ])
        func blur(_ radius: Double) -> CIImage {
            clean.applyingFilter("CIGaussianBlur", parameters: [kCIInputRadiusKey: radius])
        }
        // A short directional low-pass in the mid band emphasizes edges
        // along measured camera travel. This cannot reverse long exposures.
        let distance = hypot(shift.x, shift.y)
        let middle = distance >= 5
            ? blur(2.6).applyingFilter("CIMotionBlur", parameters: [
                kCIInputRadiusKey: min(8, distance * 0.38), kCIInputAngleKey: atan2(shift.y, shift.x)
            ]) : blur(4.2)
        let light = CIVector(x: CGFloat(exp2(Double(grade.exposure))), y: CGFloat(grade.contrast),
                             z: CGFloat(grade.shadows), w: CGFloat(grade.highlights))
        let color = CIVector(x: CGFloat(grade.saturation), y: CGFloat(grade.warmth),
                             z: CGFloat(grade.tint), w: CGFloat(grade.detail))
        let sharpened = Self.detailKernel?.apply(extent: image.extent,
            arguments: [clean, blur(1.7), middle, blur(14), light, color]) ?? image
        if sx == 1 && sy == 1 { return sharpened.cropped(to: bounds) }
        return sharpened.clampedToExtent().applyingFilter("CILanczosScaleTransform", parameters: [
            "inputScale": sy, "inputAspectRatio": sx / sy
        ]).cropped(to: bounds)
    }

    // Sample one still for the editor; keep the full export's filter radii.
    func preview(_ image: CIImage, original: Bool, video: Bool, output: URL) throws {
        guard Self.detailKernel != nil else { throw Failure.filter }
        let rect = image.extent
        let normalized = image.transformed(by: CGAffineTransform(translationX: -rect.minX, y: -rect.minY))
        let result = original ? normalized : enhance(normalized, to: rect.size, video: video)
        let factor = min(1, 960 / max(rect.width, rect.height))
        let thumb = result.transformed(by: CGAffineTransform(scaleX: factor, y: factor))
        let quality = CIImageRepresentationOption(rawValue: kCGImageDestinationLossyCompressionQuality as String)
        try context.writeJPEGRepresentation(of: thumb, to: output, colorSpace: space, options: [quality: 0.94])
    }

    func photo(_ input: URL, _ output: URL) throws {
        guard Self.detailKernel != nil else { throw Failure.filter }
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
    private var older: CVPixelBuffer?
    private var priorShift: CGPoint?
    private var lastTime: CMTime = .invalid
    private var offset = CGPoint.zero

    private func blend(_ image: CIImage, old: CVPixelBuffer, shift: CGPoint, weight: CGFloat) -> CIImage {
            let aligned = CIImage(cvPixelBuffer: old).clampedToExtent()
                .transformed(by: CGAffineTransform(translationX: shift.x, y: shift.y))
            // Suppress history where the aligned frames disagree.
            let delta = image.applyingFilter("CIDifferenceBlendMode", parameters: [kCIInputBackgroundImageKey: aligned])
            let v = CIVector(x: -3, y: -5, z: -2, w: 0)
            let mask = delta.applyingFilter("CIColorMatrix", parameters: [
                "inputRVector": v, "inputGVector": v, "inputBVector": v,
                "inputBiasVector": CIVector(x: 0.46, y: 0.46, z: 0.46, w: 0)
            ]).applyingFilter("CIColorClamp", parameters: [
                "inputMaxComponents": CIVector(x: weight, y: weight, z: weight, w: 1)
            ])
            return aligned.applyingFilter("CIBlendWithMask", parameters: [
                kCIInputBackgroundImageKey: image, kCIInputMaskImageKey: mask
            ]).cropped(to: image.extent)
    }

    private func frame(_ pixels: CVPixelBuffer, time: CMTime, stabilize: Bool, size: CGSize) -> CIImage {
        var image = CIImage(cvPixelBuffer: pixels)
        let rect = image.extent
        let dt = CMTimeSubtract(time, lastTime).seconds
        if let old = previous, dt > 0, dt < 0.13, let shift = Self.translation(old, pixels) {
            let amount = CGFloat(min(1, grade.denoise))
            if amount > 0 { image = blend(image, old: old, shift: shift, weight: 0.38 * amount) }
            if let older, let priorShift, hypot(shift.x, shift.y) < 12,
               hypot(priorShift.x, priorShift.y) < 12 {
                let total = CGPoint(x: shift.x+priorShift.x, y: shift.y+priorShift.y)
                if amount > 0 { image = blend(image, old: older, shift: total, weight: 0.22 * amount) }
            }
            older = old
            priorShift = shift
            let decay = CGFloat(exp(-dt / 0.13))
            func correction(_ prior: CGFloat, _ movement: CGFloat, _ length: CGFloat) -> CGFloat {
                let limit = length * 0.04
                return min(limit, max(-limit, (prior-movement)*decay))
            }
            offset.x = correction(offset.x, shift.x, rect.width)
            offset.y = correction(offset.y, shift.y, rect.height)
        } else {
            offset = .zero
            older = nil
            priorShift = nil
        }
        previous = pixels
        lastTime = time
        if stabilize {
            let crop = rect.insetBy(dx: rect.width*0.045, dy: rect.height*0.045)
            let move = CGAffineTransform(translationX: offset.x-crop.minX, y: offset.y-crop.minY)
            image = image.transformed(by: move).cropped(to: CGRect(origin: .zero, size: crop.size))
        }
        return enhance(image, to: size, video: true, shift: priorShift ?? .zero)
    }

    func video(_ input: URL, _ output: URL, stabilize: Bool, large: Bool = false, progress: (Int) -> Void) throws {
        guard Self.detailKernel != nil else { throw Failure.filter }
        let asset = AVURLAsset(url: input)
        guard !cancelled, let track = asset.tracks(withMediaType: .video).first,
              track.naturalSize.width > 0, track.naturalSize.height > 0,
              max(track.naturalSize.width,track.naturalSize.height) <= 3840,
              asset.duration.seconds.isFinite, asset.duration.seconds > 0 else { throw Failure.invalidInput }
        let size = Self.videoSize(track.naturalSize, large: large)
        let reader = try AVAssetReader(asset: asset)
        let writer = try AVAssetWriter(outputURL: output, fileType: .mp4)
        let source = AVAssetReaderTrackOutput(track: track, outputSettings: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange
        ])
        func settings(_ codec: AVVideoCodecType) -> [String: Any] {
            let rate = size.width * size.height * (codec == .hevc ? 3.4 : 5.2)
            return [
                AVVideoCodecKey: codec, AVVideoWidthKey: Int(size.width),
                AVVideoHeightKey: Int(size.height), AVVideoCompressionPropertiesKey: [
                    AVVideoAverageBitRateKey: min(25_000_000, max(2_000_000, Int(rate))),
                    AVVideoAllowFrameReorderingKey: false
                ]
            ]
        }
        let usesHEVC = AVAssetExportSession.exportPresets(compatibleWith: asset)
            .contains(AVAssetExportPresetHEVCHighestQuality) &&
            writer.canApply(outputSettings: settings(.hevc), forMediaType: .video)
        let sink = AVAssetWriterInput(mediaType: .video, outputSettings: settings(usesHEVC ? .hevc : .h264))
        sink.mediaTimeScale = track.naturalTimeScale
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
            // Preserve original AAC packets and timestamps, including 16 kHz mono.
            guard let raw = track.formatDescriptions.first else { throw Failure.invalidInput }
            let format = raw as! CMFormatDescription
            let passthrough = CMFormatDescriptionGetMediaSubType(format) == kAudioFormatMPEG4AAC
            let pcm: [String: Any] = [
                AVFormatIDKey: kAudioFormatLinearPCM, AVLinearPCMBitDepthKey: 16,
                AVLinearPCMIsFloatKey: false, AVLinearPCMIsNonInterleaved: false
            ]
            let aac: [String: Any] = [
                AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 44100,
                AVNumberOfChannelsKey: 2, AVEncoderBitRateKey: 128000
            ]
            let src = AVAssetReaderTrackOutput(track: track, outputSettings: passthrough ? nil : pcm)
            let dst = AVAssetWriterInput(mediaType: .audio, outputSettings: passthrough ? nil : aac,
                                         sourceFormatHint: passthrough ? format : nil)
            guard reader.canAdd(src), writer.canAdd(dst) else { throw Failure.encoder }
            reader.add(src)
            writer.add(dst)
            audio = (src,dst)
        }
        defer {
            previous = nil
            older = nil
            priorShift = nil
            lastTime = .invalid
            offset = .zero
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
