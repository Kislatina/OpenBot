import AVFoundation
import OpenBotCore
import SwiftUI

@MainActor @Observable
final class ChatDictation {
    enum Phase { case idle, preparing, listening, finishing }
    private(set) var phase = Phase.idle
    private(set) var confirmed = ""
    private(set) var pending = ""
    private(set) var levels: [CGFloat] = []
    var error: String?
    var active: Bool { phase != .idle }

    private typealias Audio = AsyncThrowingStream<[Float], Error>
    private var input: Audio.Continuation?
    private var engine: AVAudioEngine?
    private var task: Task<Void, Never>?
    private var sendAfterFinish = false
    private var deviceObserver: NSObjectProtocol?

    func start(config: LocalVoiceSTTPluginConfig, completion: @escaping (String, Bool) -> Void) {
        guard !active else { return }
        error = nil
        confirmed = ""
        pending = ""
        levels = []
        sendAfterFinish = false
        phase = .preparing
        task = Task {
            do {
                guard config.enabled else { throw LocalSTTError.pluginDisabled }
                guard Bundle.main.object(forInfoDictionaryKey: "NSMicrophoneUsageDescription") != nil else {
                    throw DictationError("Open the packaged OpenBot app to use the microphone.")
                }
                guard await AVCaptureDevice.requestAccess(for: .audio) else {
                    throw DictationError("Allow OpenBot in System Settings → Privacy & Security → Microphone.")
                }
                try Task.checkCancellation()
                let engine = AVAudioEngine()
                let node = engine.inputNode
                let format = node.outputFormat(forBus: 0)
                guard format.sampleRate > 0, format.channelCount > 0, format.commonFormat == .pcmFormatFloat32 else {
                    throw DictationError("Choose an available microphone in Sound settings.")
                }
                let (audio, sink) = Audio.makeStream(bufferingPolicy: .bufferingOldest(128))
                self.engine = engine
                input = sink
                Self.installTap(node, sink)
                deviceObserver = NotificationCenter.default.addObserver(
                    forName: .AVAudioEngineConfigurationChange, object: engine, queue: nil
                ) { _ in sink.finish(throwing: DictationError("Audio input changed. Start dictation again.")) }
                try engine.start()
                phase = .listening
                let result = try await Self.recognize(audio, rate: format.sampleRate, config: config) { [weak self] text, level in
                    guard let self, !Task.isCancelled else { return }
                    if self.confirmed != text.confirmed { self.confirmed = text.confirmed }
                    if self.pending != text.pending { self.pending = text.pending }
                    self.levels = Array(self.levels.suffix(199)) + [level]
                }
                try Task.checkCancellation()
                stopInput()
                phase = .idle
                task = nil
                let final = result.trimmingCharacters(in: .whitespacesAndNewlines)
                if final.isEmpty { error = "No speech detected. Try again." }
                completion(final, sendAfterFinish && !final.isEmpty)
            } catch {
                guard !Task.isCancelled else { return }
                stopInput()
                phase = .idle
                task = nil
                self.error = error.localizedDescription
                completion(confirmed + pending, false)
            }
        }
    }

    func finish(send: Bool) {
        guard phase == .listening else { return }
        sendAfterFinish = send
        phase = .finishing
        stopInput()
    }

    func cancel() {
        task?.cancel()
        task = nil
        stopInput()
        phase = .idle
    }

    private func stopInput() {
        if let deviceObserver { NotificationCenter.default.removeObserver(deviceObserver) }
        deviceObserver = nil
        engine?.inputNode.removeTap(onBus: 0)
        engine?.stop()
        engine = nil
        input?.finish()
        input = nil
    }

    // Audio callbacks must never inherit the main actor or wait for inference.
    nonisolated private static func installTap(_ node: AVAudioInputNode, _ sink: Audio.Continuation) {
        node.installTap(onBus: 0, bufferSize: 2048, format: nil) { buffer, _ in
            guard let channel = buffer.floatChannelData?[0], buffer.frameLength > 0 else { return }
            let samples = Array(UnsafeBufferPointer(start: channel, count: Int(buffer.frameLength)))
            if case .dropped = sink.yield(samples) {
                sink.finish(throwing: DictationError("Dictation fell behind. Try again with less CPU load."))
            }
        }
    }

    @concurrent private static func recognize(
        _ audio: Audio, rate: Double, config: LocalVoiceSTTPluginConfig,
        update: @MainActor @Sendable (LiveTranscript, CGFloat) -> Void
    ) async throws -> String {
        let session = try LiveTranscription(config: config)
        guard let source = AVAudioFormat(standardFormatWithSampleRate: rate, channels: 1),
              let target = AVAudioFormat(standardFormatWithSampleRate: 16_000, channels: 1),
              let converter = AVAudioConverter(from: source, to: target) else {
            throw DictationError("Cannot convert microphone audio to 16 kHz.")
        }
        for try await samples in audio {
            try Task.checkCancellation()
            let capacity = AVAudioFrameCount(ceil(Double(samples.count) * 16_000 / rate)) + 128
            guard let input = AVAudioPCMBuffer(pcmFormat: source, frameCapacity: AVAudioFrameCount(samples.count)),
                  let output = AVAudioPCMBuffer(pcmFormat: target, frameCapacity: capacity) else {
                throw DictationError("Cannot allocate the dictation buffer.")
            }
            input.frameLength = input.frameCapacity
            input.floatChannelData![0].update(from: samples, count: samples.count)
            var supplied = false
            var failure: NSError?
            let status = converter.convert(to: output, error: &failure) { _, flag in
                if supplied { flag.pointee = .noDataNow; return nil }
                supplied = true
                flag.pointee = .haveData
                return input
            }
            if let failure { throw failure }
            guard status != .error else { throw DictationError("Microphone conversion failed.") }
            guard output.frameLength > 0 else { continue }
            let pcm = Array(UnsafeBufferPointer(start: output.floatChannelData![0], count: Int(output.frameLength)))
            let rms = sqrt(pcm.reduce(Float.zero) { $0 + $1 * $1 } / Float(pcm.count))
            let result = try session.consume(pcm)
            await update(result, CGFloat(min(1, sqrt(rms * 8))))
        }
        try Task.checkCancellation()
        return try session.finish().text
    }
}

struct DictationWaveform: View {
    let levels: [CGFloat]

    var body: some View {
        Canvas { context, size in
            let count = Int(size.width / 5)
            let visible = levels.suffix(count)
            for i in 0..<count {
                let index = levels.count - count + i
                let height = max(2, index < 0 ? 0 : visible[index] * size.height)
                let rect = CGRect(x: CGFloat(i) * 5, y: (size.height - height) / 2, width: 2, height: height)
                let opacity = index < 0 ? 0.19 : 0.35 + 0.4 * Double(i) / Double(count)
                context.fill(Path(roundedRect: rect, cornerRadius: 1), with: .color(.primary.opacity(opacity)))
            }
        }
        .frame(height: 24)
        .accessibilityLabel("Listening")
    }
}
