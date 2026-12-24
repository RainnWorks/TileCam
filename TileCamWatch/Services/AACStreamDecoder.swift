import AVFoundation
import os

private let log = Logger(subsystem: "works.rainn.tilecam.watch", category: "AACDecoder")

/// Decodes a stream of ADTS AAC chunks into PCM buffers in a given output format.
///
/// The AAC decoder and the resampler are kept between chunks: AAC frames depend on
/// the decoder state left by the previous frame, so decoding each chunk on its own
/// would drop audio at every chunk boundary.
struct AACStreamDecoder {
    private var streamHeader: ADTS.Header?
    private var aacFormat: AVAudioFormat?
    private var pcmFormat: AVAudioFormat?
    private var decoder: AVAudioConverter?
    private var resampler: AVAudioConverter?
    private var resamplerTarget: AVAudioFormat?

    /// AAC always decodes 1024 PCM frames per packet.
    private static let framesPerPacket: AVAudioFrameCount = 1024

    /// Decodes every whole ADTS frame in `data`. Returns buffers in `outputFormat`.
    mutating func decode(_ data: Data, to outputFormat: AVAudioFormat) -> [AVAudioPCMBuffer] {
        let all = ADTS.frames(in: data)
        guard let first = all.first else { return [] }
        if !setUp(for: first.header) { return [] }
        // A format change mid-chunk is handled from the next chunk on.
        let frames = all.filter { sameFormat($0.header, first.header) }
        guard let aacFormat, let pcmFormat, let decoder else { return [] }

        let maxPacket = frames.map(\.payload.count).max() ?? 0
        let input = AVAudioCompressedBuffer(
            format: aacFormat,
            packetCapacity: AVAudioPacketCount(frames.count),
            maximumPacketSize: maxPacket
        )
        var offset = 0
        for (index, frame) in frames.enumerated() {
            frame.payload.withUnsafeBytes { raw in
                input.data.advanced(by: offset).copyMemory(from: raw.baseAddress!, byteCount: raw.count)
            }
            input.packetDescriptions?[index] = AudioStreamPacketDescription(
                mStartOffset: Int64(offset),
                mVariableFramesInPacket: 0,
                mDataByteSize: UInt32(frame.payload.count)
            )
            offset += frame.payload.count
            input.packetCount = AVAudioPacketCount(index + 1)
        }
        input.byteLength = UInt32(offset)

        guard let pcm = AVAudioPCMBuffer(
            pcmFormat: pcmFormat,
            frameCapacity: AVAudioFrameCount(input.packetCount) * Self.framesPerPacket
        ) else { return [] }

        var fed = false
        var error: NSError?
        let status = decoder.convert(to: pcm, error: &error) { _, outStatus in
            if fed {
                outStatus.pointee = .noDataNow
                return nil
            }
            fed = true
            outStatus.pointee = .haveData
            return input
        }
        if status == .error {
            log.error("AAC decode failed: \(String(describing: error))")
            return []
        }
        guard pcm.frameLength > 0 else { return [] }
        if pcmFormat == outputFormat { return [pcm] }
        return resample(pcm, to: outputFormat).map { [$0] } ?? []
    }

    private func sameFormat(_ a: ADTS.Header, _ b: ADTS.Header) -> Bool {
        a.sampleRate == b.sampleRate && a.channels == b.channels
    }

    /// Builds the decoder for this stream's sample rate and channel count, or
    /// rebuilds it if they changed. Returns false if AAC can't be decoded here.
    private mutating func setUp(for header: ADTS.Header) -> Bool {
        if let current = streamHeader, sameFormat(current, header), decoder != nil { return true }
        var asbd = AudioStreamBasicDescription(
            mSampleRate: header.sampleRate,
            mFormatID: kAudioFormatMPEG4AAC,
            mFormatFlags: 0,
            mBytesPerPacket: 0,
            mFramesPerPacket: Self.framesPerPacket,
            mBytesPerFrame: 0,
            mChannelsPerFrame: header.channels,
            mBitsPerChannel: 0,
            mReserved: 0
        )
        guard let aac = AVAudioFormat(streamDescription: &asbd),
              let pcm = AVAudioFormat(standardFormatWithSampleRate: header.sampleRate,
                                      channels: AVAudioChannelCount(header.channels)),
              let converter = AVAudioConverter(from: aac, to: pcm)
        else {
            log.error("No AAC decoder for \(header.sampleRate) Hz, \(header.channels) ch")
            return false
        }
        streamHeader = header
        aacFormat = aac
        pcmFormat = pcm
        decoder = converter
        resampler = nil
        resamplerTarget = nil
        return true
    }

    private mutating func resample(_ buffer: AVAudioPCMBuffer, to outputFormat: AVAudioFormat) -> AVAudioPCMBuffer? {
        if resampler == nil || resamplerTarget != outputFormat {
            resampler = AVAudioConverter(from: buffer.format, to: outputFormat)
            resamplerTarget = outputFormat
        }
        guard let resampler else { return nil }
        let capacity = AVAudioFrameCount(
            (Double(buffer.frameLength) * outputFormat.sampleRate / buffer.format.sampleRate).rounded(.up)
        ) + 32
        guard let out = AVAudioPCMBuffer(pcmFormat: outputFormat, frameCapacity: capacity) else { return nil }
        var fed = false
        var error: NSError?
        _ = resampler.convert(to: out, error: &error) { _, outStatus in
            if fed {
                outStatus.pointee = .noDataNow
                return nil
            }
            fed = true
            outStatus.pointee = .haveData
            return buffer
        }
        return out.frameLength > 0 ? out : nil
    }
}
