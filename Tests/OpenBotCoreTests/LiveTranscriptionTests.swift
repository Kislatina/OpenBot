import Foundation
import Testing
@testable import OpenBotCore

struct LiveTranscriptionTests {
    @Test func revisionsAndPunctuation() throws {
        var transcript = LiveTranscript()
        try transcript.apply(Data(#"[{"type":"partial","open":[{"text":"One"}],"tail":[{"text":"too"}]}]"#.utf8))
        #expect(transcript.text == "One too")
        try transcript.apply(Data(#"[{"type":"commit","words":[{"text":"One"}]},{"type":"partial","tail":[{"text":"two"}]}]"#.utf8))
        #expect(transcript.text == "One two")
        try transcript.apply(Data(#"[{"type":"commit","words":[{"text":"two"},{"text":"!","join":true}]}]"#.utf8))
        #expect(transcript.text == "One two!")
        try transcript.apply(Data(#"[{"type":"replace","words":[{"text":"One."},{"text":"\n"},{"text":"Two."}]}]"#.utf8), final: true)
        #expect(transcript.text == "One.\nTwo.")
        #expect(transcript.pending.isEmpty)
    }

    @Test func disabledPlugin() {
        #expect(throws: LocalSTTError.self) { _ = try LiveTranscription(config: .init(enabled: false)) }
    }

    // Optional real-device fixture: mono Float32, 16 kHz, several seconds of speech.
    @Test(.enabled(if: ProcessInfo.processInfo.environment["OPENBOT_TEST_PCM"] != nil))
    func streamingSpeech() throws {
        let path = try #require(ProcessInfo.processInfo.environment["OPENBOT_TEST_PCM"])
        let data = try Data(contentsOf: URL(fileURLWithPath: path))
        let samples = data.withUnsafeBytes { Array($0.bindMemory(to: Float.self)) }
        let session = try LiveTranscription(config: .init())
        var partials = Set<String>()
        for index in stride(from: 0, to: samples.count, by: 800) {
            let result = try session.consume(Array(samples[index..<min(index + 800, samples.count)]))
            if !result.pending.isEmpty { partials.insert(result.text) }
        }
        let result = try session.finish()
        #expect(partials.count > 1)
        #expect(!result.confirmed.isEmpty)
        #expect(result.pending.isEmpty)
    }
}
