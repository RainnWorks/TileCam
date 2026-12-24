import Foundation

/// AAC audio in ADTS framing, as go2rtc serves it from `/api/stream.aac`.
/// The iPhone builds these frames (FMP4AudioDemuxer); the Watch decodes them.
enum ADTS {
    struct Header: Equatable {
        /// Sample rate in Hz.
        let sampleRate: Double
        let channels: UInt32
        /// Length of the header (7, or 9 with a CRC).
        let headerLength: Int
        /// Length of the whole frame, header included.
        let frameLength: Int
    }

    private static let sampleRates: [Double] = [
        96000, 88200, 64000, 48000, 44100, 32000, 24000, 22050, 16000, 12000, 11025, 8000, 7350,
    ]

    /// Parses the ADTS header starting at `offset`, or nil if there is none there.
    static func header(in data: Data, at offset: Int) -> Header? {
        let base = data.startIndex + offset
        guard offset >= 0, data.count - offset >= 7 else { return nil }
        let b0 = data[base], b1 = data[base + 1], b2 = data[base + 2]
        let b3 = data[base + 3], b4 = data[base + 4], b5 = data[base + 5]
        // 12-bit sync word, then layer must be 0.
        guard b0 == 0xFF, b1 & 0xF6 == 0xF0 else { return nil }
        let rateIndex = Int((b2 >> 2) & 0x0F)
        guard rateIndex < sampleRates.count else { return nil }
        let channels = UInt32(((b2 & 0x01) << 2) | (b3 >> 6))
        let headerLength = (b1 & 0x01) == 1 ? 7 : 9
        let frameLength = (Int(b3 & 0x03) << 11) | (Int(b4) << 3) | Int(b5 >> 5)
        guard channels > 0, frameLength > headerLength else { return nil }
        return Header(
            sampleRate: sampleRates[rateIndex],
            channels: channels,
            headerLength: headerLength,
            frameLength: frameLength
        )
    }

    /// Splits `data` into frames: each frame's header and its raw AAC payload.
    static func frames(in data: Data) -> [(header: Header, payload: Data)] {
        var result: [(Header, Data)] = []
        var offset = 0
        while offset < data.count {
            guard let h = header(in: data, at: offset), offset + h.frameLength <= data.count else {
                offset += 1
                continue
            }
            let start = data.startIndex + offset
            result.append((h, data.subdata(in: (start + h.headerLength)..<(start + h.frameLength))))
            offset += h.frameLength
        }
        return result
    }
}
