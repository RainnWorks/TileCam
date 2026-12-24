import AVFoundation

// Feeds a go2rtc-shaped audio-only MP4 (41 AAC frames of a 440 Hz tone, 8 kHz mono)
// through the iPhone demuxer in odd-sized pieces, chunks it like the iPhone does,
// and decodes it like the Watch does. Checks every frame arrives and plays.
let mp4 = try Data(contentsOf: URL(fileURLWithPath: CommandLine.arguments[1]))
var demuxer = FMP4AudioDemuxer()
var messages: [Data] = []
var outgoing = Data()
var i = 0
while i < mp4.count {
    let n = min(513, mp4.count - i)
    outgoing.append(demuxer.append(mp4.subdata(in: i..<(i + n))))
    i += n
    if outgoing.count >= 2048 { messages.append(outgoing); outgoing = Data() }
}
if !outgoing.isEmpty { messages.append(outgoing) }
let adtsFrames = messages.reduce(0) { $0 + ADTS.frames(in: $1).count }
print("config:", demuxer.audioConfig.map { "\($0)" } ?? "nil", "messages:", messages.count, "ADTS frames:", adtsFrames)
precondition(demuxer.audioConfig == .init(objectType: 2, frequencyIndex: 11, channelConfig: 1))
precondition(adtsFrames == 41, "expected 41 frames")

let output = AVAudioFormat(standardFormatWithSampleRate: 48000, channels: 2)!
var decoder = AACStreamDecoder()
var total: AVAudioFrameCount = 0
var sumSquares: Double = 0
for message in messages {
    for buffer in decoder.decode(message, to: output) {
        total += buffer.frameLength
        let ch = buffer.floatChannelData![0]
        for f in 0..<Int(buffer.frameLength) { sumSquares += Double(ch[f] * ch[f]) }
    }
}
let rms = (sumSquares / Double(max(total, 1))).squareRoot()
let expected = 41.0 * 1024 / 8000 * 48000
print("decoded frames at 48 kHz:", total, "expected about", Int(expected), "rms:", rms)
precondition(Double(total) > expected * 0.9, "too little audio decoded")
precondition(rms > 0.05, "decoded audio is silent")
print("PASS")
