import CoreMedia
import Foundation
import VideoToolbox

/// Hardware H.264 in low-latency mode: one frame in, one frame out, no reordering.
final class Encoder {
    private var session: VTCompressionSession?

    init?(width: Int, height: Int, bitrate: Int) {
        let spec: [CFString: Any] = [
            kVTVideoEncoderSpecification_EnableLowLatencyRateControl: true,
            kVTVideoEncoderSpecification_RequireHardwareAcceleratedVideoEncoder: true,
        ]
        guard VTCompressionSessionCreate(allocator: nil, width: Int32(width), height: Int32(height),
                codecType: kCMVideoCodecType_H264, encoderSpecification: spec as CFDictionary,
                imageBufferAttributes: nil, compressedDataAllocator: nil, outputCallback: nil,
                refcon: nil, compressionSessionOut: &session) == noErr, let s = session else { return nil }
        let props: [CFString: Any] = [
            kVTCompressionPropertyKey_RealTime: true,
            kVTCompressionPropertyKey_ProfileLevel: kVTProfileLevel_H264_ConstrainedHigh_AutoLevel,
            kVTCompressionPropertyKey_AllowFrameReordering: false,
            kVTCompressionPropertyKey_ExpectedFrameRate: 60,
            kVTCompressionPropertyKey_MaxKeyFrameInterval: 1_000_000,
            kVTCompressionPropertyKey_ColorPrimaries: kCMFormatDescriptionColorPrimaries_ITU_R_709_2,
            kVTCompressionPropertyKey_TransferFunction: kCMFormatDescriptionTransferFunction_ITU_R_709_2,
            kVTCompressionPropertyKey_YCbCrMatrix: kCMFormatDescriptionYCbCrMatrix_ITU_R_709_2,
        ]
        for (k, v) in props where VTSessionSetProperty(s, key: k, value: v as CFTypeRef) != noErr {
            NSLog("TabScreen: encoder ignored %@", k as String)
        }
        setBitrate(bitrate)
        VTCompressionSessionPrepareToEncodeFrames(s)
    }

    deinit { if let s = session { VTCompressionSessionInvalidate(s) } }

    func setBitrate(_ b: Int) {
        if let s = session { VTSessionSetProperty(s, key: kVTCompressionPropertyKey_AverageBitRate, value: b as CFNumber) }
    }

    /// `done` runs on a VideoToolbox thread. nil means the frame was dropped.
    func encode(_ image: CVPixelBuffer, time: CMTime, key: Bool, done: @escaping ((data: Data, key: Bool)?) -> Void) {
        guard let s = session else { return done(nil) }
        let opts = key ? [kVTEncodeFrameOptionKey_ForceKeyFrame: true] as CFDictionary : nil
        let st = VTCompressionSessionEncodeFrame(s, imageBuffer: image, presentationTimeStamp: time,
            duration: .invalid, frameProperties: opts, infoFlagsOut: nil) { status, _, sample in
            guard status == noErr, let sample else { return done(nil) }
            done(Encoder.annexB(sample))
        }
        if st != noErr { done(nil) }
    }

    private static func annexB(_ sample: CMSampleBuffer) -> (Data, Bool)? {
        guard let block = CMSampleBufferGetDataBuffer(sample) else { return nil }
        let att = (CMSampleBufferGetSampleAttachmentsArray(sample, createIfNecessary: false) as? [[CFString: Any]])?.first
        let key = !(att?[kCMSampleAttachmentKey_NotSync] as? Bool ?? false)
        let start: [UInt8] = [0, 0, 0, 1]
        var out = Data()
        if key, let f = CMSampleBufferGetFormatDescription(sample) {
            for i in 0..<2 {
                var p: UnsafePointer<UInt8>?; var n = 0
                guard CMVideoFormatDescriptionGetH264ParameterSetAtIndex(f, parameterSetIndex: i, parameterSetPointerOut: &p,
                    parameterSetSizeOut: &n, parameterSetCountOut: nil, nalUnitHeaderLengthOut: nil) == noErr, let p else { return nil }
                out.append(contentsOf: start); out.append(p, count: n)
            }
        }
        let len = CMBlockBufferGetDataLength(block)
        var raw = [UInt8](repeating: 0, count: len)
        guard CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: len, destination: &raw) == noErr else { return nil }
        // Swap each 4-byte length for a start code (same size, so in place).
        var i = 0
        while i + 4 <= len {
            let n = Int(raw[i]) << 24 | Int(raw[i+1]) << 16 | Int(raw[i+2]) << 8 | Int(raw[i+3])
            raw.replaceSubrange(i..<i+4, with: start)
            i += 4 + n
        }
        out.append(contentsOf: raw)
        return (out, key)
    }
}
