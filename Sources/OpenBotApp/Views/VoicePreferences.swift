import AVFoundation
import SwiftUI

@MainActor @Observable
final class ReplySpeaker: NSObject, AVSpeechSynthesizerDelegate {
    static let shared = ReplySpeaker()
    private let synthesizer = AVSpeechSynthesizer()
    private var current: ObjectIdentifier?
    private(set) var playing: String?

    private override init() {
        super.init()
        synthesizer.delegate = self
    }

    func stop() {
        playing = nil
        current = nil
        synthesizer.stopSpeaking(at: .immediate)
    }

    func toggle(_ text: String, id: String, voice: AVSpeechSynthesisVoice? = nil) {
        let wasPlaying = playing == id
        stop()
        guard !wasPlaying else { return }
        let utterance = AVSpeechUtterance(string: text)
        let defaults = UserDefaults.standard
        utterance.voice = voice ?? defaults.string(forKey: "replyVoice").flatMap { AVSpeechSynthesisVoice(identifier: $0) }
        let speed = defaults.integer(forKey: "replySpeed")
        utterance.rate = AVSpeechUtteranceDefaultSpeechRate + Float(speed) * 0.09
        current = ObjectIdentifier(utterance)
        playing = id
        synthesizer.speak(utterance)
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        let id = ObjectIdentifier(utterance)
        Task { @MainActor in
            if current == id {
                playing = nil
                current = nil
            }
        }
    }
}

struct VoicePreferences: View {
    @AppStorage("replyVoice") private var selected = ""
    @AppStorage("replySpeed") private var speed = 0
    @State private var voices = AVSpeechSynthesisVoice.speechVoices()
    private let speaker = ReplySpeaker.shared

    private var active: AVSpeechSynthesisVoice? {
        voices.first { $0.identifier == selected } ?? AVSpeechSynthesisVoice(language: AVSpeechSynthesisVoice.currentLanguageCode()) ?? voices.first
    }

    var body: some View {
        OBPageContainer {
            if let active {
                PreferenceCard {
                    ScrollView(.horizontal) {
                        HStack(spacing: 16) {
                            ForEach(voices.filter { $0.language == active.language }, id: \.identifier) { voice in
                                voiceTile(voice, chosen: voice.identifier == active.identifier)
                            }
                        }.padding(20)
                    }
                    .defaultScrollAnchor(.center, for: .alignment)
                    .defaultScrollAnchor(.leading, for: .initialOffset)
                    Divider().padding(.horizontal)
                    OBRow(title: "Speed") {
                        OBSegmentedControl(label: "Reading speed", options: [OBSegmentedOption(value: -1, title: "Slow"),
                                                     OBSegmentedOption(value: 0, title: "Normal"),
                                                     OBSegmentedOption(value: 1, title: "Fast")], selection: $speed)
                    }
                    Divider().padding(.horizontal)
                    OBRow(title: "Speech language") {
                        Picker("Speech language", selection: Binding(get: { active.language }, set: { language in
                            speaker.stop()
                            selected = voices.first { $0.language == language }?.identifier ?? ""
                        })) {
                            ForEach(Set(voices.map(\.language)).sorted(), id: \.self) { code in
                                Text(Locale(identifier: "en").localizedString(forIdentifier: code) ?? code).tag(code)
                            }
                        }.labelsHidden().fixedSize()
                    }
                }
                Text("Choose the speaker beside a reply to hear it in \(active.name)’s voice. Playback uses voices installed on this Mac.")
                    .foregroundStyle(.secondary).padding(.horizontal, 14)
            } else {
                ContentUnavailableView("No speech voices available", systemImage: "speaker.slash")
            }
        }
        .onDisappear {
            if speaker.playing?.hasPrefix("sample:") == true { speaker.stop() }
        }
    }

    private func voiceTile(_ voice: AVSpeechSynthesisVoice, chosen: Bool) -> some View {
        let id = "sample:" + voice.identifier
        let playing = speaker.playing == id
        let seed = voice.name.utf8.reduce(0) { $0 + Int($1) }
        return VStack(spacing: 12) {
            ZStack(alignment: .bottomTrailing) {
                Button { selected = voice.identifier } label: {
                    Circle().fill(chosen ? Color.blue.opacity(0.28) : Color.primary.opacity(0.06))
                        .frame(width: 92, height: 92)
                        .overlay {
                            HStack(spacing: 3) {
                                ForEach(0..<13, id: \.self) { index in
                                    let amplitude = abs(sin(Double(seed + index) * 0.74))
                                    Capsule().frame(width: 2.5, height: 5 + amplitude * Double(6 - abs(6 - index)) * 7)
                                }
                            }
                        }
                        .overlay {
                            if chosen { Circle().stroke(.tint, lineWidth: 2).padding(-5) }
                        }
                }.buttonStyle(.plain).accessibilityLabel("Select " + voice.name)
                Button {
                    speaker.toggle("Hello, I’m \(voice.name). This is how I sound in OpenBot.", id: id, voice: voice)
                } label: {
                    Image(systemName: playing ? "stop.fill" : "play.fill")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.primary)
                        .frame(width: 30, height: 30)
                        .background(.background, in: Circle())
                        .glassEffect(.regular.interactive(), in: .circle)
                        .shadow(color: .black.opacity(0.13), radius: 3, y: 1)
                }.buttonStyle(.plain)
                    .accessibilityLabel(playing ? "Stop preview" : "Preview " + voice.name)
            }
            Button { selected = voice.identifier } label: {
                Label(voice.name, systemImage: chosen ? "largecircle.fill.circle" : "circle")
                    .foregroundStyle(chosen ? Color.accentColor : Color.primary)
            }.buttonStyle(.plain).accessibilityAddTraits(chosen ? .isSelected : [])
        }.frame(width: 124)
    }
}
