import Foundation

public struct LocalSTTEnvironmentStatus: Equatable, Sendable {
    public let isAppleSilicon: Bool
    public let uvPath: String?
    public let pythonPath: String?
    public let ffmpegPath: String?
    public let venvInstalled: Bool
    public let backendInstalled: Bool
    public let modelCachedLocally: Bool
    public let activeModelID: String

    public var canInstall: Bool {
        (uvPath != nil || pythonPath != nil) && ffmpegPath != nil
    }

    public var isReadyToTranscribe: Bool {
        venvInstalled && backendInstalled && ffmpegPath != nil
    }

    public init(
        isAppleSilicon: Bool,
        uvPath: String?,
        pythonPath: String?,
        ffmpegPath: String?,
        venvInstalled: Bool,
        backendInstalled: Bool,
        modelCachedLocally: Bool,
        activeModelID: String
    ) {
        self.isAppleSilicon = isAppleSilicon
        self.uvPath = uvPath
        self.pythonPath = pythonPath
        self.ffmpegPath = ffmpegPath
        self.venvInstalled = venvInstalled
        self.backendInstalled = backendInstalled
        self.modelCachedLocally = modelCachedLocally
        self.activeModelID = activeModelID
    }
}

public struct VoiceTranscriptSegment: Codable, Equatable, Sendable {
    public let start: Double
    public let end: Double
    public let text: String

    public init(start: Double, end: Double, text: String) {
        self.start = start
        self.end = end
        self.text = text
    }
}

public struct VoiceTranscriptionResult: Codable, Equatable, Sendable {
    public let text: String
    public let language: String?
    public let modelID: String
    public let durationSeconds: Double
    public let processingSeconds: Double
    public let segments: [VoiceTranscriptSegment]

    public var realTimeFactor: Double {
        guard durationSeconds > 0 else { return 0 }
        return processingSeconds / durationSeconds
    }

    public init(
        text: String,
        language: String? = nil,
        modelID: String,
        durationSeconds: Double,
        processingSeconds: Double,
        segments: [VoiceTranscriptSegment] = []
    ) {
        self.text = text
        self.language = language
        self.modelID = modelID
        self.durationSeconds = durationSeconds
        self.processingSeconds = processingSeconds
        self.segments = segments
    }
}

public enum LocalSTTError: Error, LocalizedError, Sendable {
    case pluginDisabled
    case missingFFmpeg
    case missingPythonOrUV
    case runtimeNotInstalled
    case audioFileNotFound(String)
    case processFailed(exitCode: Int32, output: String)
    case invalidRunnerOutput(String)

    public var errorDescription: String? {
        switch self {
        case .pluginDisabled:
            return "The local voice transcription plugin is disabled."
        case .missingFFmpeg:
            return "ffmpeg was not found (required to decode Telegram .ogg/.opus voice messages). Install it with: brew install ffmpeg."
        case .missingPythonOrUV:
            return "Neither uv nor python3 was found to create an isolated MLX environment."
        case .runtimeNotInstalled:
            return "The local STT engine (Parakeet v3 / MLX) is not installed yet. Click \"Install Environment & Model\"."
        case .audioFileNotFound(let path):
            return "Audio file not found: \(path)"
        case .processFailed(let code, let output):
            return "Local STT error (exit code \(code)): \(output.suffix(300))"
        case .invalidRunnerOutput(let raw):
            return "Failed to parse JSON output from local model: \(raw.prefix(200))"
        }
    }
}

/// Plugin for 100% local voice message transcription (Telegram .ogg/.opus, .m4a, .wav, .mp3)
/// on Apple Silicon using NVIDIA Parakeet TDT 0.6B v3 (`parakeet-mlx`) or `mlx-whisper`.
public final class LocalVoiceSTTPlugin: Sendable {
    public init() {}

    // MARK: - Paths

    public func venvDirectory(for config: LocalVoiceSTTPluginConfig) -> URL {
        URL(fileURLWithPath: config.runtimeDirectoryPath, isDirectory: true)
            .appendingPathComponent(".venv", isDirectory: true)
    }

    public func venvPythonURL(for config: LocalVoiceSTTPluginConfig) -> URL {
        venvDirectory(for: config).appendingPathComponent("bin/python3")
    }

    public func runnerScriptURL(for config: LocalVoiceSTTPluginConfig) -> URL {
        URL(fileURLWithPath: config.runtimeDirectoryPath, isDirectory: true)
            .appendingPathComponent("transcribe_runner.py")
    }

    // MARK: - Environment Inspection

    public func inspectEnvironment(config: LocalVoiceSTTPluginConfig) -> LocalSTTEnvironmentStatus {
        let fm = FileManager.default

        #if arch(arm64)
        let isARM64 = true
        #else
        let isARM64 = false
        #endif

        let uvPath = findExecutable(named: "uv", extraCandidates: [
            "/opt/homebrew/bin/uv",
            "/usr/local/bin/uv",
            fm.homeDirectoryForCurrentUser.appendingPathComponent(".local/bin/uv").path,
            fm.homeDirectoryForCurrentUser.appendingPathComponent(".cargo/bin/uv").path
        ])
        let pythonPath = findExecutable(named: "python3", extraCandidates: [
            "/opt/homebrew/bin/python3",
            "/usr/local/bin/python3",
            "/usr/bin/python3"
        ])
        let ffmpegPath = findExecutable(named: "ffmpeg", extraCandidates: [
            "/opt/homebrew/bin/ffmpeg",
            "/usr/local/bin/ffmpeg"
        ])

        let venvPy = venvPythonURL(for: config)
        let venvInstalled = fm.isExecutableFile(atPath: venvPy.path)

        let backendBinaryName = config.modelPreset.isParakeet ? "parakeet-mlx" : "mlx_whisper"
        let backendBin = venvDirectory(for: config).appendingPathComponent("bin/\(backendBinaryName)")
        let backendInstalled = venvInstalled && fm.fileExists(atPath: backendBin.path)

        let activeModel = config.activeModelID
        let hfCacheFolderName = "models--" + activeModel.replacingOccurrences(of: "/", with: "--")
        let hfCachePath = fm.homeDirectoryForCurrentUser
            .appendingPathComponent(".cache/huggingface/hub")
            .appendingPathComponent(hfCacheFolderName)
        let modelCached = fm.fileExists(atPath: hfCachePath.path)

        return LocalSTTEnvironmentStatus(
            isAppleSilicon: isARM64,
            uvPath: uvPath,
            pythonPath: pythonPath,
            ffmpegPath: ffmpegPath,
            venvInstalled: venvInstalled,
            backendInstalled: backendInstalled,
            modelCachedLocally: modelCached,
            activeModelID: activeModel
        )
    }

    // MARK: - One-Click Local Runtime & Model Installer

    /// Creates an isolated Python environment, installs `parakeet-mlx` (or `mlx-whisper`),
    /// and when `preloadWeights == true`, downloads the model weights locally (e.g. Parakeet v3 ~2.5 GB).
    public func installRuntimeAndModel(
        config: LocalVoiceSTTPluginConfig,
        preloadWeights: Bool = true,
        onLog: (@Sendable (String) -> Void)? = nil
    ) async throws -> LocalSTTEnvironmentStatus {
        let env = inspectEnvironment(config: config)
        guard env.ffmpegPath != nil else {
            throw LocalSTTError.missingFFmpeg
        }
        guard env.uvPath != nil || env.pythonPath != nil else {
            throw LocalSTTError.missingPythonOrUV
        }

        let fm = FileManager.default
        let runtimeDir = URL(fileURLWithPath: config.runtimeDirectoryPath, isDirectory: true)
        try fm.createDirectory(at: runtimeDir, withIntermediateDirectories: true)

        // 1. Write the Python runner script
        let runnerURL = runnerScriptURL(for: config)
        try generateRunnerScript().write(to: runnerURL, atomically: true, encoding: .utf8)
        try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: runnerURL.path)

        let venvDir = venvDirectory(for: config)
        let venvPy = venvPythonURL(for: config)
        let package = config.modelPreset.backendPackage

        // 2. Create venv and install the backend package
        if let uv = env.uvPath {
            if !fm.isExecutableFile(atPath: venvPy.path) {
                onLog?("Creating isolated environment with uv...")
                _ = try await runProcess(executable: uv, arguments: ["venv", venvDir.path], onOutput: onLog)
            }
            onLog?("Installing \(package) into isolated environment...")
            _ = try await runProcess(
                executable: uv,
                arguments: ["pip", "install", "--python", venvPy.path, "-U", package],
                onOutput: onLog
            )
        } else if let python = env.pythonPath {
            if !fm.isExecutableFile(atPath: venvPy.path) {
                onLog?("Creating venv with python3...")
                _ = try await runProcess(executable: python, arguments: ["-m", "venv", venvDir.path], onOutput: onLog)
            }
            onLog?("Installing \(package) with pip...")
            _ = try await runProcess(
                executable: venvPy.path,
                arguments: ["-m", "pip", "install", "-U", package],
                onOutput: onLog
            )
        }

        // 3. Pre-download model weights from HuggingFace into the local cache
        if preloadWeights {
            onLog?("Downloading local model weights for \(config.activeModelID)...")
            let backendFlag = config.modelPreset.isParakeet ? "parakeet" : "whisper"
            _ = try await runProcess(
                executable: venvPy.path,
                arguments: [
                    runnerURL.path,
                    "--backend", backendFlag,
                    "--model", config.activeModelID,
                    "--download-only"
                ],
                onOutput: onLog
            )
        }

        onLog?("Local model \(config.activeModelID) is ready for offline use.")
        return inspectEnvironment(config: config)
    }

    // MARK: - Local Voice Transcription Pipeline

    /// Transcribes a user voice message (including Telegram `.ogg`/`.oga`/`.opus`, `.m4a`, `.wav`, `.mp3`)
    /// completely locally on Mac without sending audio to the cloud.
    public func transcribeAudio(
        at audioURL: URL,
        config: LocalVoiceSTTPluginConfig
    ) async throws -> VoiceTranscriptionResult {
        guard config.enabled else {
            throw LocalSTTError.pluginDisabled
        }
        guard FileManager.default.fileExists(atPath: audioURL.path) else {
            throw LocalSTTError.audioFileNotFound(audioURL.path)
        }

        let env = inspectEnvironment(config: config)
        guard env.ffmpegPath != nil else {
            throw LocalSTTError.missingFFmpeg
        }
        guard env.isReadyToTranscribe else {
            throw LocalSTTError.runtimeNotInstalled
        }

        let runnerURL = runnerScriptURL(for: config)
        if !FileManager.default.fileExists(atPath: runnerURL.path) {
            try generateRunnerScript().write(to: runnerURL, atomically: true, encoding: .utf8)
        }

        let backendFlag = config.modelPreset.isParakeet ? "parakeet" : "whisper"
        var args = [
            runnerURL.path,
            "--backend", backendFlag,
            "--model", config.activeModelID,
            "--audio", audioURL.path,
            "--decoding", config.decodingMode
        ]
        if config.languageHint != "auto", !config.languageHint.isEmpty {
            args.append(contentsOf: ["--language", config.languageHint])
        }

        let output = try await runProcess(
            executable: venvPythonURL(for: config).path,
            arguments: args,
            extraPathDirs: [URL(fileURLWithPath: env.ffmpegPath!).deletingLastPathComponent().path]
        )

        // The runner prints the final JSON prefixed with OPENBOT_STT_JSON:
        let lines = output.components(separatedBy: .newlines)
        guard let jsonLine = lines.last(where: { $0.hasPrefix("OPENBOT_STT_JSON:") }) else {
            throw LocalSTTError.invalidRunnerOutput(output)
        }
        let jsonString = String(jsonLine.dropFirst("OPENBOT_STT_JSON:".count))
        guard let jsonData = jsonString.data(using: .utf8) else {
            throw LocalSTTError.invalidRunnerOutput(jsonString)
        }

        do {
            return try JSONDecoder().decode(VoiceTranscriptionResult.self, from: jsonData)
        } catch {
            throw LocalSTTError.invalidRunnerOutput(error.localizedDescription)
        }
    }

    // MARK: - Embedded Python MLX Runner

    public func generateRunnerScript() -> String {
        """
        #!/usr/bin/env python3
        \"\"\"OpenBot Local Voice STT Runner (Parakeet TDT v3 MLX / MLX Whisper).\"\"\"
        import argparse
        import json
        import sys
        import time

        def run_parakeet(model_id: str, audio_path: str | None, download_only: bool):
            from parakeet_mlx import from_pretrained
            t0 = time.perf_counter()
            model = from_pretrained(model_id)
            if download_only:
                print(f"[parakeet-mlx] Model cached and loaded in {time.perf_counter() - t0:.2f}s", flush=True)
                return

            t_start = time.perf_counter()
            result = model.transcribe(audio_path)
            elapsed = time.perf_counter() - t_start

            segments = []
            duration = 0.0
            sentences = getattr(result, "sentences", None) or []
            for s in sentences:
                start = float(getattr(s, "start", 0.0) or 0.0)
                end = float(getattr(s, "end", 0.0) or 0.0)
                text = str(getattr(s, "text", "")).strip()
                if end > duration:
                    duration = end
                if text:
                    segments.append({"start": start, "end": end, "text": text})

            payload = {
                "text": str(getattr(result, "text", "")).strip(),
                "language": None,
                "modelID": model_id,
                "durationSeconds": duration,
                "processingSeconds": elapsed,
                "segments": segments,
            }
            print("OPENBOT_STT_JSON:" + json.dumps(payload, ensure_ascii=False), flush=True)

        def run_whisper(model_id: str, audio_path: str | None, language: str | None, download_only: bool):
            import mlx_whisper
            if download_only:
                from huggingface_hub import snapshot_download
                snapshot_download(repo_id=model_id)
                print(f"[mlx-whisper] Model cached: {model_id}", flush=True)
                return

            t_start = time.perf_counter()
            kwargs = {"path_or_hf_repo": model_id}
            if language:
                kwargs["language"] = language
            result = mlx_whisper.transcribe(audio_path, **kwargs)
            elapsed = time.perf_counter() - t_start

            segments = []
            duration = 0.0
            for s in result.get("segments", []):
                start = float(s.get("start", 0.0))
                end = float(s.get("end", 0.0))
                if end > duration:
                    duration = end
                segments.append({"start": start, "end": end, "text": str(s.get("text", "")).strip()})

            payload = {
                "text": str(result.get("text", "")).strip(),
                "language": result.get("language"),
                "modelID": model_id,
                "durationSeconds": duration,
                "processingSeconds": elapsed,
                "segments": segments,
            }
            print("OPENBOT_STT_JSON:" + json.dumps(payload, ensure_ascii=False), flush=True)

        def main():
            parser = argparse.ArgumentParser()
            parser.add_argument("--backend", choices=["parakeet", "whisper"], required=True)
            parser.add_argument("--model", required=True)
            parser.add_argument("--audio", default=None)
            parser.add_argument("--language", default=None)
            parser.add_argument("--decoding", default="greedy")
            parser.add_argument("--download-only", action="store_true")
            args = parser.parse_args()

            if args.backend == "parakeet":
                run_parakeet(args.model, args.audio, args.download_only)
            else:
                run_whisper(args.model, args.audio, args.language, args.download_only)

        if __name__ == "__main__":
            sys.exit(main())
        """
    }

    // MARK: - Process Runner Helpers

    private func findExecutable(named name: String, extraCandidates: [String]) -> String? {
        let fm = FileManager.default
        for path in extraCandidates where fm.isExecutableFile(atPath: path) {
            return path
        }
        if let envPath = ProcessInfo.processInfo.environment["PATH"] {
            for dir in envPath.split(separator: ":") {
                let full = String(dir) + "/" + name
                if fm.isExecutableFile(atPath: full) {
                    return full
                }
            }
        }
        return nil
    }

    private func runProcess(
        executable: String,
        arguments: [String],
        extraPathDirs: [String] = [],
        onOutput: (@Sendable (String) -> Void)? = nil
    ) async throws -> String {
        try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                let process = Process()
                process.executableURL = URL(fileURLWithPath: executable)
                process.arguments = arguments

                var env = ProcessInfo.processInfo.environment
                let basePath = env["PATH"] ?? "/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin"
                let combinedDirs = (extraPathDirs + ["/opt/homebrew/bin", "/usr/local/bin", basePath]).joined(separator: ":")
                env["PATH"] = combinedDirs
                env["PYTHONUNBUFFERED"] = "1"
                process.environment = env

                let pipe = Pipe()
                process.standardOutput = pipe
                process.standardError = pipe

                final class LockedStringBuffer: @unchecked Sendable {
                    private let lock = NSLock()
                    private var storage = ""

                    func append(_ chunk: String) {
                        lock.lock()
                        storage += chunk
                        lock.unlock()
                    }

                    func snapshot() -> String {
                        lock.lock()
                        defer { lock.unlock() }
                        return storage
                    }
                }

                let buffer = LockedStringBuffer()

                pipe.fileHandleForReading.readabilityHandler = { handle in
                    let data = handle.availableData
                    guard !data.isEmpty, let chunk = String(data: data, encoding: .utf8) else { return }
                    buffer.append(chunk)
                    onOutput?(chunk)
                }

                do {
                    try process.run()
                    process.waitUntilExit()
                    pipe.fileHandleForReading.readabilityHandler = nil
                    let tail = pipe.fileHandleForReading.readDataToEndOfFile()
                    if let tailStr = String(data: tail, encoding: .utf8), !tailStr.isEmpty {
                        buffer.append(tailStr)
                        onOutput?(tailStr)
                    }

                    let finalOutput = buffer.snapshot()
                    if process.terminationStatus == 0 {
                        continuation.resume(returning: finalOutput)
                    } else {
                        continuation.resume(throwing: LocalSTTError.processFailed(
                            exitCode: process.terminationStatus,
                            output: finalOutput
                        ))
                    }
                } catch {
                    continuation.resume(throwing: error)
                }
            }
        }
    }
}
