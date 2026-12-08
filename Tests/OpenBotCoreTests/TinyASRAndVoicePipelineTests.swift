import Foundation
import Testing
@testable import OpenBotCore

@Suite("TinyASR, Parakeet Fallback & STT→AI→TTS Voice Pipeline Tests")
struct TinyASRAndVoicePipelineTests {

    @Test("TinyASR runner script compiles cleanly in Python 3")
    func testTinyASRRunnerCompilesInPython() throws {
        let plugin = LocalVoiceSTTPlugin()
        let script = plugin.generateTinyASRRunnerScript()
        #expect(script.contains("tinyasr_load"))
        #expect(script.contains("tinyasr_set_para"))
        #expect(script.contains("tinyasr_file_next"))

        let tmp = FileManager.default.temporaryDirectory
            .appendingPathComponent("openbot-tinyasr-runner-\(UUID().uuidString).py")
        defer { try? FileManager.default.removeItem(at: tmp) }
        try script.write(to: tmp, atomically: true, encoding: .utf8)

        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/python3")
        proc.arguments = ["-m", "py_compile", tmp.path]
        let pipe = Pipe()
        proc.standardError = pipe
        try proc.run()
        proc.waitUntilExit()
        let err = String(data: pipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
        #expect(proc.terminationStatus == 0, "Python syntax error in tinyasr_runner.py: \(err)")
    }

    @Test("Transcript quality heuristic flags empty, sparse, and repetitive TinyASR results for Parakeet fallback")
    func testTranscriptQualityHeuristic() {
        let empty = VoiceTranscriptionResult(
            text: "   ",
            modelID: "tinyasr/en-ru-uk",
            engine: "tinyasr",
            durationSeconds: 3.5,
            processingSeconds: 0.2
        )
        #expect(LocalVoiceSTTPlugin.assessLowQualityReason(for: empty) != nil)

        let sparse = VoiceTranscriptionResult(
            text: "ну да",
            modelID: "tinyasr/en-ru-uk",
            engine: "tinyasr",
            durationSeconds: 10.0,
            processingSeconds: 0.4
        )
        #expect(LocalVoiceSTTPlugin.assessLowQualityReason(for: sparse) != nil)

        let repetitive = VoiceTranscriptionResult(
            text: "test test test test test",
            modelID: "tinyasr/en-ru-uk",
            engine: "tinyasr",
            durationSeconds: 4.0,
            processingSeconds: 0.2
        )
        #expect(LocalVoiceSTTPlugin.assessLowQualityReason(for: repetitive) != nil)

        let healthy = VoiceTranscriptionResult(
            text: "Привет, проверь пожалуйста календарь на завтра и напиши краткий план.",
            modelID: "tinyasr/en-ru-uk",
            engine: "tinyasr",
            durationSeconds: 4.5,
            processingSeconds: 0.18
        )
        #expect(LocalVoiceSTTPlugin.assessLowQualityReason(for: healthy) == nil)
    }

    @Test("RealtimeVoiceService validates both Realtime Native and STT→AI→TTS Pipeline modes")
    func testRealtimeAndPipelineValidation() {
        let service = RealtimeVoiceService()
        let readySTTEnv = LocalSTTEnvironmentStatus(
            isAppleSilicon: true,
            uvPath: "/opt/homebrew/bin/uv",
            pythonPath: "/usr/bin/python3",
            ffmpegPath: "/opt/homebrew/bin/ffmpeg",
            cargoPath: "/opt/homebrew/bin/cargo",
            clangPath: "/usr/bin/clang",
            gitPath: "/usr/bin/git",
            venvInstalled: true,
            backendInstalled: true,
            parakeetInstalled: true,
            whisperInstalled: false,
            modelCachedLocally: true,
            tinyASRLibraryInstalled: true,
            tinyASRModelCached: true,
            tinyASRVADCached: true,
            primaryEngine: .tinyASR,
            activeModelID: "tinyasr/en-ru-uk"
        )

        var cfg = RealtimeVoiceConfig(enabled: true, callMode: .sttModelTTS)
        cfg.pipeline.ttsProvider = .macOSSay

        // Pipeline ready with macOS say + AI key + TinyASR
        let readyPipe = service.validate(
            config: cfg,
            hasAPIKey: false,
            hasAIKey: true,
            hasTTSKey: false,
            sttEnvironment: readySTTEnv,
            aiProvider: .openRouter
        )
        #expect(readyPipe.isReady)
        #expect(readyPipe.summary.contains("STT → AI → TTS"))

        // Pipeline blocked when AI key is missing for cloud provider
        let missingAI = service.validate(
            config: cfg,
            hasAPIKey: false,
            hasAIKey: false,
            hasTTSKey: false,
            sttEnvironment: readySTTEnv,
            aiProvider: .openRouter
        )
        #expect(!missingAI.isReady)

        // Pipeline ready with Ollama (no AI API key needed)
        let ollamaPipe = service.validate(
            config: cfg,
            hasAPIKey: false,
            hasAIKey: false,
            hasTTSKey: false,
            sttEnvironment: readySTTEnv,
            aiProvider: .ollama
        )
        #expect(ollamaPipe.isReady)

        // Fish Audio TTS requires dedicated TTS API key for remote api.fish.audio
        cfg.pipeline.ttsProvider = .fishAudio
        cfg.pipeline.ttsEndpointURL = VoiceTTSProvider.fishAudio.defaultEndpoint
        cfg.pipeline.ttsModel = VoiceTTSProvider.fishAudio.defaultModel
        let fishNoKey = service.validate(
            config: cfg,
            hasAPIKey: false,
            hasAIKey: true,
            hasTTSKey: false,
            sttEnvironment: readySTTEnv,
            aiProvider: .openRouter
        )
        #expect(!fishNoKey.isReady)
        #expect(fishNoKey.summary.contains("Fish Audio"))

        let fishWithKey = service.validate(
            config: cfg,
            hasAPIKey: false,
            hasAIKey: true,
            hasTTSKey: true,
            sttEnvironment: readySTTEnv,
            aiProvider: .openRouter
        )
        #expect(fishWithKey.isReady)
    }

    @Test("ChatCommandRouter parses /voice, /stt, and /callmode switching commands")
    func testVoiceChatCommands() {
        #expect(ChatCommandRouter.parse("/voice") == .voice(.status))
        #expect(ChatCommandRouter.parse("/voice status") == .voice(.status))
        #expect(ChatCommandRouter.parse("/voice stt tinyasr") == .voice(.setSTT(.tinyASR)))
        #expect(ChatCommandRouter.parse("/stt parakeet") == .voice(.setSTT(.parakeetMLX)))
        #expect(ChatCommandRouter.parse("/stt whisper") == .voice(.setSTT(.whisperMLX)))
        #expect(ChatCommandRouter.parse("/voice call pipeline") == .voice(.setCallMode(.sttModelTTS)))
        #expect(ChatCommandRouter.parse("/callmode realtime") == .voice(.setCallMode(.realtimeNative)))
        #expect(ChatCommandRouter.parse("/voice tts macos Milena") == .voice(.setTTS(.macOSSay, voice: "Milena")))
        #expect(ChatCommandRouter.parse("/voice tts fish 7f92f8afb8ec43bf81429cc1c9199cb1") == .voice(.setTTS(.fishAudio, voice: "7f92f8afb8ec43bf81429cc1c9199cb1")))
        #expect(ChatCommandRouter.parse("/voice tts fish.audio") == .voice(.setTTS(.fishAudio, voice: nil)))
        #expect(ChatCommandRouter.parse("/voice tts openai nova") == .voice(.setTTS(.openAICompatible, voice: "nova")))
        #expect(ChatCommandRouter.parse("/voice fallback off") == .voice(.setFallback(false)))
        #expect(ChatCommandRouter.parse("/voice fallback on") == .voice(.setFallback(true)))
    }

    @Test("ToolBlockParser extracts VOICE_RETRANSCRIBE in bracket and XML/JSON forms")
    func testVoiceRetranscribeToolExtraction() {
        let bracket = "Let me check that.\n[[VOICE_RETRANSCRIBE]]\nparakeet\n[[/VOICE_RETRANSCRIBE]]"
        #expect(ToolBlockParser.extract(named: "VOICE_RETRANSCRIBE", from: bracket) == "parakeet")

        let jsonCall = #"<tool_call>{"name": "VOICE_RETRANSCRIBE", "arguments": {"engine": "parakeet"}}</tool_call>"#
        #expect(ToolBlockParser.extract(named: "VOICE_RETRANSCRIBE", from: jsonCall) == "parakeet")
    }

    @Test("SystemSkillsCatalog includes built-in system-voice-stt-calls skill")
    func testVoiceSystemSkillRegistered() {
        let skill = SystemSkillsCatalog.skill(withID: "system-voice-stt-calls")
        #expect(skill != nil)
        #expect(skill?.instructions.contains("VOICE_RETRANSCRIBE") == true)
        #expect(skill?.instructions.contains("/voice") == true)
        #expect(skill?.instructions.contains("stt_model_tts") == true)
    }

    @Test("TelegramAgentDaemon script includes TinyASR streaming & STT→AI→TTS pipeline and compiles cleanly")
    func testDaemonPipelineScriptCompiles() throws {
        let daemon = TelegramAgentDaemon(runtimeDirectory: URL(fileURLWithPath: "/tmp/openbot-test-daemon", isDirectory: true))
        let script = daemon.generateDaemonScript()
        #expect(script.contains("class TinyASRStreamingBridge:"))
        #expect(script.contains("def synthesize_tts_pcm("))
        #expect(script.contains("api.fish.audio/v1/tts"))
        #expect(script.contains("reference_id"))
        #expect(script.contains("def run_pipeline_ai_completion("))
        #expect(script.contains("async def _pipeline_call_loop(self)"))

        let tmp = FileManager.default.temporaryDirectory
            .appendingPathComponent("openbot-daemon-pipeline-\(UUID().uuidString).py")
        defer { try? FileManager.default.removeItem(at: tmp) }
        try script.write(to: tmp, atomically: true, encoding: .utf8)

        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/python3")
        proc.arguments = ["-m", "py_compile", tmp.path]
        let pipe = Pipe()
        proc.standardError = pipe
        try proc.run()
        proc.waitUntilExit()
        let err = String(data: pipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
        #expect(proc.terminationStatus == 0, "Python syntax error in daemon script: \(err)")
    }
}
