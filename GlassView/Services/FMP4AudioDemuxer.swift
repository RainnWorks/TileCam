import Foundation

/// Turns go2rtc's audio-only fragmented MP4 (`/api/stream.mp4?src=…&audio=aac`)
/// into ADTS AAC frames the Watch can decode.
///
/// go2rtc has no MP3 endpoint, and `/api/stream.aac` only copies AAC audio. Its MP4
/// output transcodes other camera audio (G.711 PCMA/PCMU, PCM) to AAC by itself, so
/// this path works for every camera without changing the server config.
///
/// The stream is `ftyp`, `moov`, then `moof`+`mdat` pairs, one audio track.
/// Feed bytes as they arrive; complete frames come back as ADTS data.
struct FMP4AudioDemuxer {
    private var buffer = Data()
    private var config: AudioConfig?
    private var pendingSampleSizes: [Int] = []

    struct AudioConfig: Equatable {
        /// MPEG-4 audio object type (2 = AAC LC).
        let objectType: UInt8
        let frequencyIndex: UInt8
        let channelConfig: UInt8
    }

    /// Appends bytes and returns ADTS data for every complete sample so far.
    mutating func append(_ bytes: Data) -> Data {
        buffer.append(bytes)
        var out = Data()
        while let (type, payload, total) = nextBox() {
            switch type {
            case "moov":
                config = Self.audioConfig(inMoov: payload)
            case "moof":
                pendingSampleSizes = Self.sampleSizes(inMoof: payload)
            case "mdat":
                if let config {
                    var offset = payload.startIndex
                    for size in pendingSampleSizes where offset + size <= payload.endIndex {
                        out.append(Self.adtsHeader(config, payloadLength: size))
                        out.append(payload[offset..<(offset + size)])
                        offset += size
                    }
                }
                pendingSampleSizes = []
            default:
                break
            }
            buffer = buffer.subdata(in: (buffer.startIndex + total)..<buffer.endIndex)
        }
        return out
    }

    var audioConfig: AudioConfig? { config }

    // MARK: - Boxes

    /// The next complete top-level box in the buffer: its type, payload and full size.
    private func nextBox() -> (String, Data, Int)? {
        guard let (type, headerLength, size) = Self.boxHeader(buffer, at: buffer.startIndex) else { return nil }
        guard size >= headerLength, buffer.count >= size else { return nil }
        let start = buffer.startIndex
        return (type, buffer.subdata(in: (start + headerLength)..<(start + size)), size)
    }

    /// Type, header length and total size of the box at `index`.
    private static func boxHeader(_ data: Data, at index: Int) -> (String, Int, Int)? {
        guard data.endIndex - index >= 8 else { return nil }
        var size = Int(readUInt32(data, index))
        let typeBytes = data[(index + 4)..<(index + 8)]
        let type = String(decoding: typeBytes, as: UTF8.self)
        var headerLength = 8
        if size == 1 {
            guard data.endIndex - index >= 16 else { return nil }
            size = Int(readUInt64(data, index + 8))
            headerLength = 16
        } else if size == 0 {
            return nil // "to end of file": never used in a live stream
        }
        return (type, headerLength, size)
    }

    /// Child boxes of a container payload, as (type, payload).
    private static func children(_ data: Data) -> [(String, Data)] {
        var result: [(String, Data)] = []
        var index = data.startIndex
        while let (type, headerLength, size) = boxHeader(data, at: index),
              size >= headerLength, index + size <= data.endIndex {
            result.append((type, data.subdata(in: (index + headerLength)..<(index + size))))
            index += size
        }
        return result
    }

    private static func find(_ path: [String], in data: Data) -> Data? {
        guard let first = path.first else { return data }
        for (type, payload) in children(data) where type == first {
            if let found = find(Array(path.dropFirst()), in: payload) { return found }
        }
        return nil
    }

    // MARK: - moov: AudioSpecificConfig

    static func audioConfig(inMoov moov: Data) -> AudioConfig? {
        guard let stsd = find(["trak", "mdia", "minf", "stbl", "stsd"], in: moov),
              stsd.count > 8 else { return nil }
        // stsd: version/flags (4), entry count (4), then sample entries.
        let entries = stsd.subdata(in: (stsd.startIndex + 8)..<stsd.endIndex)
        guard let mp4a = children(entries).first(where: { $0.0 == "mp4a" })?.1,
              mp4a.count > 28 else { return nil }
        // AudioSampleEntry fields take 28 bytes; child boxes (esds) follow.
        let sub = mp4a.subdata(in: (mp4a.startIndex + 28)..<mp4a.endIndex)
        guard let esds = children(sub).first(where: { $0.0 == "esds" })?.1,
              let asc = decoderSpecificInfo(inESDS: esds), asc.count >= 2 else { return nil }
        let b0 = asc[asc.startIndex], b1 = asc[asc.startIndex + 1]
        let objectType = b0 >> 3
        let frequencyIndex = ((b0 & 0x07) << 1) | (b1 >> 7)
        let channelConfig = (b1 >> 3) & 0x0F
        guard (1...4).contains(objectType), frequencyIndex < 13, channelConfig > 0 else { return nil }
        return AudioConfig(objectType: objectType, frequencyIndex: frequencyIndex, channelConfig: channelConfig)
    }

    /// Walks the esds descriptors (ES 0x03 > DecoderConfig 0x04 > DecoderSpecificInfo 0x05).
    private static func decoderSpecificInfo(inESDS esds: Data) -> Data? {
        var index = esds.startIndex + 4 // version/flags
        func readDescriptor() -> (tag: UInt8, start: Int, length: Int)? {
            guard index < esds.endIndex else { return nil }
            let tag = esds[index]
            index += 1
            var length = 0
            for _ in 0..<4 {
                guard index < esds.endIndex else { return nil }
                let b = esds[index]
                index += 1
                length = (length << 7) | Int(b & 0x7F)
                if b & 0x80 == 0 { break }
            }
            return (tag, index, length)
        }
        guard let es = readDescriptor(), es.tag == 0x03, index + 3 <= esds.endIndex else { return nil }
        let flags = esds[index + 2]
        index += 3 // ES_ID (2), flags (1)
        if flags & 0x80 != 0 { index += 2 } // dependsOn_ES_ID
        if flags & 0x40 != 0, index < esds.endIndex { index += 1 + Int(esds[index]) } // URL
        if flags & 0x20 != 0 { index += 2 } // OCR_ES_ID
        guard let dc = readDescriptor(), dc.tag == 0x04 else { return nil }
        index += 13 // objectType, streamType, bufferSize, maxBitrate, avgBitrate
        guard let dsi = readDescriptor(), dsi.tag == 0x05, dsi.start + dsi.length <= esds.endIndex else { return nil }
        return esds.subdata(in: dsi.start..<(dsi.start + dsi.length))
    }

    // MARK: - moof: sample sizes

    static func sampleSizes(inMoof moof: Data) -> [Int] {
        guard let traf = find(["traf"], in: moof) else { return [] }
        var defaultSize = 0
        var sizes: [Int] = []
        for (type, box) in children(traf) {
            guard box.count >= 4 else { continue }
            let flags = Int(readUInt32(box, box.startIndex)) & 0x00FF_FFFF
            var index = box.startIndex + 4
            if type == "tfhd" {
                index += 4 // track ID
                if flags & 0x01 != 0 { index += 8 } // base data offset
                if flags & 0x02 != 0 { index += 4 } // sample description index
                if flags & 0x08 != 0 { index += 4 } // default sample duration
                if flags & 0x10 != 0, index + 4 <= box.endIndex { defaultSize = Int(readUInt32(box, index)) }
            } else if type == "trun" {
                guard index + 4 <= box.endIndex else { continue }
                let count = Int(readUInt32(box, index))
                index += 4
                if flags & 0x01 != 0 { index += 4 } // data offset
                if flags & 0x04 != 0 { index += 4 } // first sample flags
                for _ in 0..<count {
                    if flags & 0x100 != 0 { index += 4 } // duration
                    var size = defaultSize
                    if flags & 0x200 != 0 {
                        guard index + 4 <= box.endIndex else { break }
                        size = Int(readUInt32(box, index))
                        index += 4
                    }
                    if flags & 0x400 != 0 { index += 4 } // flags
                    if flags & 0x800 != 0 { index += 4 } // composition offset
                    if size > 0 { sizes.append(size) }
                }
            }
        }
        return sizes
    }

    // MARK: - ADTS

    static func adtsHeader(_ c: AudioConfig, payloadLength: Int) -> Data {
        let length = payloadLength + 7
        let profile = (c.objectType - 1) & 0x03
        return Data([
            0xFF,
            0xF1, // MPEG-4, layer 0, no CRC
            (profile << 6) | ((c.frequencyIndex & 0x0F) << 2) | ((c.channelConfig >> 2) & 0x01),
            ((c.channelConfig & 0x03) << 6) | UInt8((length >> 11) & 0x03),
            UInt8((length >> 3) & 0xFF),
            UInt8((length & 0x07) << 5) | 0x1F,
            0xFC,
        ])
    }

    // MARK: - Bytes

    private static func readUInt32(_ d: Data, _ i: Int) -> UInt32 {
        (UInt32(d[i]) << 24) | (UInt32(d[i + 1]) << 16) | (UInt32(d[i + 2]) << 8) | UInt32(d[i + 3])
    }

    private static func readUInt64(_ d: Data, _ i: Int) -> UInt64 {
        (UInt64(readUInt32(d, i)) << 32) | UInt64(readUInt32(d, i + 4))
    }
}
