import CoreMedia
import VideoToolbox

/// Which picture may go out, and how large the pictures may be. The phone confirms each picture with `K`.
struct RemoteFlow {
    /// Pictures that are being encoded. They have no number yet.
    private(set) var encoding: [TimeInterval] = []
    private var sent: [(number: UInt32, at: TimeInterval, isKey: Bool, count: Int)] = []
    private var next: UInt32 = 1
    /// The fastest answers: of the session, of the last seconds and of the seconds before. A phone that goes from Wi-Fi to 5G gets a new one.
    private var best = Double.infinity, part = Double.infinity, partBefore = Double.infinity, partStart = 0.0
    private(set) var bitrate: Double
    private var waited = 0.0, lastChange = 0.0
    /// What went out and what arrived in the last second.
    private var out: [(at: TimeInterval, count: Int)] = [], arrived: [(at: TimeInterval, count: Int)] = []
    private static let lowest = 1_000_000.0, highest = 25_000_000.0

    init(bitrate: Double) { self.bitrate = min(max(bitrate, Self.lowest), Self.highest) }

    /// Nil until a normal picture was confirmed. A full one is large, so its time says little about the way.
    private var fastest: Double? { let now = min(part, partBefore); return now.isFinite ? min(now, best + 0.25) : nil }
    var onTheWay: Int { encoding.count + sent.count }

    /// The rule of the contract: at most one on its way, or the oldest one is younger than the fastest answer plus 50 ms.
    func mayEncode(_ now: TimeInterval) -> Bool {
        guard onTheWay > 1, let oldest = sent.first?.at ?? encoding.first else { return true }
        return fastest.map { now - oldest < $0 + 0.05 } ?? false
    }
    mutating func begin(_ now: TimeInterval) { encoding.append(now) }
    /// The encoder made nothing out of this picture.
    mutating func drop() { if !encoding.isEmpty { encoding.removeFirst() } }
    mutating func send(_ count: Int, isKey: Bool, _ now: TimeInterval) -> UInt32 {
        drop()
        defer { next &+= 1 }
        sent.append((next, now, isKey, count))
        out.append((now, count))
        out.removeAll { now - $0.at > 1 }
        return next
    }
    mutating func confirm(_ number: UInt32, _ now: TimeInterval) {
        guard let index = sent.firstIndex(where: { $0.number == number }) else { return }
        let picture = sent[index], answer = max(0.001, now - picture.at)
        arrived.append((now, sent[...index].reduce(0) { $0 + $1.count }))
        arrived.removeAll { now - $0.at > 1 }
        sent.removeFirst(index + 1)
        if now - partStart > 4 { partStart = now; partBefore = part; part = .infinity }
        if picture.isKey {
            // The first large picture shows how much the line carries.
            let carries = Double(picture.count) * 8 / answer
            if carries < bitrate { bitrate = max(Self.lowest, carries * 0.8); lastChange = now }
            return
        }
        best = min(best, answer); part = min(part, answer)
        waited += (max(0, answer - (fastest ?? answer)) - waited) * 0.2
        if waited > 0.03, now - lastChange > max(0.2, answer) {
            let carries = waited > 0.1 ? Double(arrived.reduce(0) { $0 + $1.count }) * 8 * 0.9 : .infinity
            bitrate = max(Self.lowest, min(bitrate * 0.75, carries)); lastChange = now
        } else if waited < 0.01, now - lastChange > 0.4, Double(out.reduce(0) { $0 + $1.count }) * 8 > bitrate * 0.5 {
            bitrate = min(Self.highest, bitrate * 1.12); lastChange = now
        }
    }
    /// The phone starts to decode again, so nothing from before counts.
    mutating func forget() { sent = [] }
}

/// HEVC with the low-delay mode of the hardware. One encoder has one size.
final class RemoteEncoder {
    struct Picture { var format: Data?; var data: Data; var isKey: Bool; var time: UInt64 }
    let width: Int, height: Int
    private let session: VTCompressionSession
    private var rate = 0.0
    private var lastFormat: Data?
    private var last = CMTime.invalid

    /// The first encoder of a program takes long, so it starts while the phone still signs.
    static let warmUp: Void = { _ = RemoteEncoder(width: 1280, height: 720, fps: 60, bitrate: 1_000_000) }()

    init?(width: Int, height: Int, fps: Int, bitrate: Double) {
        self.width = width; self.height = height
        func make(_ spec: [CFString: Any]) -> VTCompressionSession? {
            var new: VTCompressionSession?
            return VTCompressionSessionCreate(allocator: nil, width: Int32(width), height: Int32(height), codecType: kCMVideoCodecType_HEVC, encoderSpecification: spec as CFDictionary, imageBufferAttributes: nil, compressedDataAllocator: nil, outputCallback: nil, refcon: nil, compressionSessionOut: &new) == noErr ? new : nil
        }
        // An older Mac has no low-delay mode for HEVC.
        guard let session = make([kVTVideoEncoderSpecification_EnableLowLatencyRateControl: true]) ?? make([:]) else { return nil }
        self.session = session
        set(kVTCompressionPropertyKey_RealTime, true)
        set(kVTCompressionPropertyKey_AllowFrameReordering, false)
        set(kVTCompressionPropertyKey_ProfileLevel, kVTProfileLevel_HEVC_Main_AutoLevel)
        set(kVTCompressionPropertyKey_ExpectedFrameRate, fps)
        set(kVTCompressionPropertyKey_MaxKeyFrameInterval, Int32.max)
        set(kVTCompressionPropertyKey_ColorPrimaries, kCVImageBufferColorPrimaries_ITU_R_709_2)
        set(kVTCompressionPropertyKey_TransferFunction, kCVImageBufferTransferFunction_sRGB)
        set(kVTCompressionPropertyKey_YCbCrMatrix, kCVImageBufferYCbCrMatrix_ITU_R_709_2)
        use(bitrate)
        VTCompressionSessionPrepareToEncodeFrames(session)
    }
    deinit { VTCompressionSessionInvalidate(session) }
    private func set(_ key: CFString, _ value: Any) { VTSessionSetProperty(session, key: key, value: value as CFTypeRef) }
    func use(_ bitrate: Double) {
        guard bitrate != rate else { return }
        rate = bitrate
        set(kVTCompressionPropertyKey_AverageBitRate, Int(bitrate))
    }

    /// Encodes one picture. `done` gets nil when the encoder leaves it out. It is called on `queue`, in order.
    func encode(_ buffer: CVPixelBuffer, at time: UInt64, isKey: Bool, on queue: DispatchQueue, done: @escaping (Picture?) -> Void) {
        var stamp = CMTime(value: Int64(time), timescale: 1_000_000)
        if last.isValid, stamp <= last { stamp = last + CMTime(value: 1, timescale: 1_000_000) }
        last = stamp
        let options = isKey ? [kVTEncodeFrameOptionKey_ForceKeyFrame: true] as CFDictionary : nil
        let status = VTCompressionSessionEncodeFrame(session, imageBuffer: buffer, presentationTimeStamp: stamp, duration: .invalid, frameProperties: options, infoFlagsOut: nil) { [weak self] status, flags, sample in
            let sample = status == noErr && !flags.contains(.frameDropped) ? sample : nil
            queue.async { done(sample.flatMap { self?.picture($0, time) }) }
        }
        if status != noErr { queue.async { done(nil) } }
    }
    private func picture(_ sample: CMSampleBuffer, _ time: UInt64) -> Picture? {
        guard let block = CMSampleBufferGetDataBuffer(sample), let format = CMSampleBufferGetFormatDescription(sample) else { return nil }
        var data = Data(count: CMBlockBufferGetDataLength(block))
        guard data.withUnsafeMutableBytes({ CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: $0.count, destination: $0.baseAddress!) }) == noErr else { return nil }
        let info = (CMSampleBufferGetSampleAttachmentsArray(sample, createIfNecessary: false) as? [[CFString: Any]])?.first
        let isKey = info?[kCMSampleAttachmentKey_NotSync] as? Bool != true
        let sets = isKey ? Self.sets(format) : nil
        defer { if let sets { lastFormat = sets } }
        return Picture(format: sets == lastFormat ? nil : sets, data: data, isKey: isKey, time: time)
    }
    /// The content of `G`: VPS, SPS and PPS.
    private static func sets(_ format: CMFormatDescription) -> Data? {
        var count = 0
        guard CMVideoFormatDescriptionGetHEVCParameterSetAtIndex(format, parameterSetIndex: 0, parameterSetPointerOut: nil, parameterSetSizeOut: nil, parameterSetCountOut: &count, nalUnitHeaderLengthOut: nil) == noErr else { return nil }
        var data = Data([UInt8(count)])
        for index in 0..<count {
            var pointer: UnsafePointer<UInt8>?, size = 0
            guard CMVideoFormatDescriptionGetHEVCParameterSetAtIndex(format, parameterSetIndex: index, parameterSetPointerOut: &pointer, parameterSetSizeOut: &size, parameterSetCountOut: nil, nalUnitHeaderLengthOut: nil) == noErr, let pointer else { return nil }
            data.append(big: UInt32(size))
            data.append(pointer, count: size)
        }
        return data
    }
}

extension Data {
    mutating func append<T: FixedWidthInteger>(big value: T) { Swift.withUnsafeBytes(of: value.bigEndian) { append(contentsOf: $0) } }
    /// Reads a big-endian number.
    func big<T: FixedWidthInteger>(_ type: T.Type, at offset: Int) -> T? {
        guard offset >= 0, count >= offset + MemoryLayout<T>.size else { return nil }
        return dropFirst(offset).prefix(MemoryLayout<T>.size).reduce(0) { $0 << 8 | T($1) }
    }
}
