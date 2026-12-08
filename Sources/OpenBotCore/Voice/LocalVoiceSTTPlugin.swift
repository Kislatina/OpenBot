import Foundation

public struct LocalSTTEnvironmentStatus: Equatable, Sendable {
    public let isAppleSilicon: Bool
    public let uvPath: String?
    public let pythonPath: String?
    public let ffmpegPath: String?
    public let cargoPath: String?
    public let clangPath: String?
    public let gitPath: String?
    public let venvInstalled: Bool
    public let backendInstalled: Bool
    public let parakeetInstalled: Bool
    public let whisperInstalled: Bool
    public let modelCachedLocally: Bool
    public let tinyASRLibraryInstalled: Bool
    public let tinyASRModelCached: Bool
    public let tinyASRVADCached: Bool
    public let primaryEngine: LocalSTTEngine
    public let activeModelID: String

    public var canInstall: Bool {
        (uvPath != nil || pythonPath != nil) && ffmpegPath != nil
    }

    public var canInstallTinyASR: Bool {
        cargoPath != nil && clangPath != nil && gitPath != nil && ffmpegPath != nil && pythonPath != nil
    }

    public var isTinyASRReady: Bool {
        tinyASRLibraryInstalled && tinyASRModelCached && tinyASRVADCached && ffmpegPath != nil && pythonPath != nil
    }

    public var isMLXReady: Bool {
        venvInstalled && backendInstalled && ffmpegPath != nil
    }

    public var isParakeetReady: Bool {
        venvInstalled && parakeetInstalled && ffmpegPath != nil
    }

    public var isWhisperReady: Bool {
        venvInstalled && whisperInstalled && ffmpegPath != nil
    }

    public func isReady(for engine: LocalSTTEngine) -> Bool {
        switch engine {
        case .tinyASR: return isTinyASRReady
        case .parakeetMLX: return isParakeetReady
        case .whisperMLX: return isWhisperReady
        }
    }

    public var isReadyToTranscribe: Bool {
        isReady(for: primaryEngine) || isTinyASRReady || isMLXReady
    }

    public init(
        isAppleSilicon: Bool,
        uvPath: String?,
        pythonPath: String?,
        ffmpegPath: String?,
        cargoPath: String? = nil,
        clangPath: String? = nil,
        gitPath: String? = nil,
        venvInstalled: Bool,
        backendInstalled: Bool,
        parakeetInstalled: Bool? = nil,
        whisperInstalled: Bool? = nil,
        modelCachedLocally: Bool,
        tinyASRLibraryInstalled: Bool = false,
        tinyASRModelCached: Bool = false,
        tinyASRVADCached: Bool = false,
        primaryEngine: LocalSTTEngine = .tinyASR,
        activeModelID: String
    ) {
        self.isAppleSilicon = isAppleSilicon
        self.uvPath = uvPath
        self.pythonPath = pythonPath
        self.ffmpegPath = ffmpegPath
        self.cargoPath = cargoPath
        self.clangPath = clangPath
        self.gitPath = gitPath
        self.venvInstalled = venvInstalled
        self.backendInstalled = backendInstalled
        self.parakeetInstalled = parakeetInstalled ?? backendInstalled
        self.whisperInstalled = whisperInstalled ?? false
        self.modelCachedLocally = modelCachedLocally
        self.tinyASRLibraryInstalled = tinyASRLibraryInstalled
        self.tinyASRModelCached = tinyASRModelCached
        self.tinyASRVADCached = tinyASRVADCached
        self.primaryEngine = primaryEngine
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
    public let engine: String
    public let durationSeconds: Double
    public let processingSeconds: Double
    public let segments: [VoiceTranscriptSegment]
    public let usedFallback: Bool
    public let fallbackReason: String?

    public var realTimeFactor: Double {
        guard durationSeconds > 0 else { return 0 }
        return processingSeconds / durationSeconds
    }

    public init(
        text: String,
        language: String? = nil,
        modelID: String,
        engine: String = "tinyasr",
        durationSeconds: Double,
        processingSeconds: Double,
        segments: [VoiceTranscriptSegment] = [],
        usedFallback: Bool = false,
        fallbackReason: String? = nil
    ) {
        self.text = text
        self.language = language
        self.modelID = modelID
        self.engine = engine
        self.durationSeconds = durationSeconds
        self.processingSeconds = processingSeconds
        self.segments = segments
        self.usedFallback = usedFallback
        self.fallbackReason = fallbackReason
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.text = try c.decode(String.self, forKey: .text)
        self.language = try c.decodeIfPresent(String.self, forKey: .language)
        self.modelID = try c.decode(String.self, forKey: .modelID)
        self.engine = try c.decodeIfPresent(String.self, forKey: .engine) ?? "mlx"
        self.durationSeconds = try c.decodeIfPresent(Double.self, forKey: .durationSeconds) ?? 0
        self.processingSeconds = try c.decodeIfPresent(Double.self, forKey: .processingSeconds) ?? 0
        self.segments = try c.decodeIfPresent([VoiceTranscriptSegment].self, forKey: .segments) ?? []
        self.usedFallback = try c.decodeIfPresent(Bool.self, forKey: .usedFallback) ?? false
        self.fallbackReason = try c.decodeIfPresent(String.self, forKey: .fallbackReason)
    }
}

public enum LocalSTTError: Error, LocalizedError, Sendable {
    case pluginDisabled
    case missingFFmpeg
    case missingPythonOrUV
    case missingTinyASRBuildTools(String)
    case runtimeNotInstalled
    case engineNotInstalled(LocalSTTEngine)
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
        case .missingTinyASRBuildTools(let detail):
            return "TinyASR build prerequisites missing: \(detail). Install Rust (`brew install rust`), git, and ffmpeg."
        case .runtimeNotInstalled:
            return "No local STT engine (TinyASR or Parakeet MLX) is installed yet. Install TinyASR or Parakeet in Voice (STT) settings."
        case .engineNotInstalled(let engine):
            return "\(engine.displayName) is not installed yet. Install it in Voice (STT) settings."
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
/// on macOS using TinyASR (`dkaraush/tinyasr`, default) with automatic & agent-triggered
/// NVIDIA Parakeet TDT 0.6B v3 (`parakeet-mlx`) or `mlx-whisper` fallback.
public final class LocalVoiceSTTPlugin: Sendable {
    public static let tinyASRRepoURL = "https://github.com/dkaraush/tinyasr.git"
    public static let tinyASRVADDownloadURL = "https://raw.githubusercontent.com/dkaraush/tinyasr/main/models/silero_vad.onnx.gz"
    public static let tinyASRParaDownloadURL = "https://raw.githubusercontent.com/dkaraush/tinyasr/main/models/tinypar.tpar.gz"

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

    public func tinyASRDirectory(for config: LocalVoiceSTTPluginConfig) -> URL {
        URL(fileURLWithPath: config.runtimeDirectoryPath, isDirectory: true)
            .appendingPathComponent("tinyasr", isDirectory: true)
    }

    public func tinyASRRepoDirectory(for config: LocalVoiceSTTPluginConfig) -> URL {
        tinyASRDirectory(for: config).appendingPathComponent("repo", isDirectory: true)
    }

    public func tinyASRLibraryURL(for config: LocalVoiceSTTPluginConfig) -> URL {
        tinyASRDirectory(for: config).appendingPathComponent("libtinyasr.dylib")
    }

    public func tinyASRModelsDirectory(for config: LocalVoiceSTTPluginConfig) -> URL {
        tinyASRDirectory(for: config).appendingPathComponent("models", isDirectory: true)
    }

    public func tinyASRModelURL(for config: LocalVoiceSTTPluginConfig) -> URL {
        tinyASRModelsDirectory(for: config).appendingPathComponent(config.tinyASRModel.modelFileName)
    }

    public func tinyASRVADURL(for config: LocalVoiceSTTPluginConfig) -> URL {
        tinyASRModelsDirectory(for: config).appendingPathComponent("silero_vad.onnx")
    }

    public func tinyASRParaURL(for config: LocalVoiceSTTPluginConfig) -> URL {
        tinyASRModelsDirectory(for: config).appendingPathComponent("tinypar.tpar")
    }

    public func tinyASRRunnerScriptURL(for config: LocalVoiceSTTPluginConfig) -> URL {
        URL(fileURLWithPath: config.runtimeDirectoryPath, isDirectory: true)
            .appendingPathComponent("tinyasr_runner.py")
    }

    // MARK: - Environment Inspection

    public func inspectEnvironment(config: LocalVoiceSTTPluginConfig) -> LocalSTTEnvironmentStatus {
        let fm = FileManager.default

        #if arch(arm64)
        let isARM64 = true
        #else
        let isARM64 = false
        #endif

        let home = fm.homeDirectoryForCurrentUser
        let uvPath = findExecutable(named: "uv", extraCandidates: [
            "/opt/homebrew/bin/uv",
            "/usr/local/bin/uv",
            home.appendingPathComponent(".local/bin/uv").path,
            home.appendingPathComponent(".cargo/bin/uv").path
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
        let cargoPath = findExecutable(named: "cargo", extraCandidates: [
            home.appendingPathComponent(".cargo/bin/cargo").path,
            "/opt/homebrew/bin/cargo",
            "/usr/local/bin/cargo"
        ])
        let clangPath = findExecutable(named: "clang", extraCandidates: [
            "/usr/bin/clang",
            "/opt/homebrew/opt/llvm/bin/clang"
        ])
        let gitPath = findExecutable(named: "git", extraCandidates: [
            "/usr/bin/git",
            "/opt/homebrew/bin/git",
            "/usr/local/bin/git"
        ])

        let venvPy = venvPythonURL(for: config)
        let venvInstalled = fm.isExecutableFile(atPath: venvPy.path)

        let parakeetBin = venvDirectory(for: config).appendingPathComponent("bin/parakeet-mlx")
        let whisperBin = venvDirectory(for: config).appendingPathComponent("bin/mlx_whisper")
        let parakeetInstalled = venvInstalled && fm.fileExists(atPath: parakeetBin.path)
        let whisperInstalled = venvInstalled && fm.fileExists(atPath: whisperBin.path)
        let backendInstalled = config.modelPreset.isParakeet ? parakeetInstalled : whisperInstalled

        let mlxModel = config.mlxModelID
        let hfCacheFolderName = "models--" + mlxModel.replacingOccurrences(of: "/", with: "--")
        let hfCachePath = home
            .appendingPathComponent(".cache/huggingface/hub")
            .appendingPathComponent(hfCacheFolderName)
        let modelCached = fm.fileExists(atPath: hfCachePath.path)

        let tinyLibInstalled = fm.fileExists(atPath: tinyASRLibraryURL(for: config).path)
        let tinyModelCached = fm.fileExists(atPath: tinyASRModelURL(for: config).path)
        let tinyVADCached = fm.fileExists(atPath: tinyASRVADURL(for: config).path)

        return LocalSTTEnvironmentStatus(
            isAppleSilicon: isARM64,
            uvPath: uvPath,
            pythonPath: pythonPath,
            ffmpegPath: ffmpegPath,
            cargoPath: cargoPath,
            clangPath: clangPath,
            gitPath: gitPath,
            venvInstalled: venvInstalled,
            backendInstalled: backendInstalled,
            parakeetInstalled: parakeetInstalled,
            whisperInstalled: whisperInstalled,
            modelCachedLocally: modelCached,
            tinyASRLibraryInstalled: tinyLibInstalled,
            tinyASRModelCached: tinyModelCached,
            tinyASRVADCached: tinyVADCached,
            primaryEngine: config.primaryEngine,
            activeModelID: config.activeModelID
        )
    }

    // MARK: - One-Click TinyASR Rust Library & Model Installer

    /// Clones `dkaraush/tinyasr`, builds `libtinyasr.dylib` with `--features c-api`,
    /// and downloads the selected `.tzf` model + `silero_vad.onnx` + `tinypar.tpar`.
    public func installTinyASR(
        config: LocalVoiceSTTPluginConfig,
        onLog: (@Sendable (String) -> Void)? = nil
    ) async throws -> LocalSTTEnvironmentStatus {
        let env = inspectEnvironment(config: config)
        guard env.ffmpegPath != nil else {
            throw LocalSTTError.missingFFmpeg
        }
        var missing: [String] = []
        if env.cargoPath == nil { missing.append("cargo") }
        if env.clangPath == nil { missing.append("clang") }
        if env.gitPath == nil { missing.append("git") }
        if env.pythonPath == nil { missing.append("python3") }
        guard missing.isEmpty,
              let cargo = env.cargoPath,
              let clang = env.clangPath,
              let git = env.gitPath else {
            throw LocalSTTError.missingTinyASRBuildTools(missing.joined(separator: ", "))
        }

        let fm = FileManager.default
        let runtimeDir = URL(fileURLWithPath: config.runtimeDirectoryPath, isDirectory: true)
        let tinyDir = tinyASRDirectory(for: config)
        let repoDir = tinyASRRepoDirectory(for: config)
        let modelsDir = tinyASRModelsDirectory(for: config)
        try fm.createDirectory(at: runtimeDir, withIntermediateDirectories: true)
        try fm.createDirectory(at: tinyDir, withIntermediateDirectories: true)
        try fm.createDirectory(at: modelsDir, withIntermediateDirectories: true)

        // 1. Write the TinyASR Python ctypes runner script
        let runnerURL = tinyASRRunnerScriptURL(for: config)
        try generateTinyASRRunnerScript().write(to: runnerURL, atomically: true, encoding: .utf8)
        try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: runnerURL.path)

        // 2. Clone or update dkaraush/tinyasr
        if fm.fileExists(atPath: repoDir.appendingPathComponent(".git").path) {
            onLog?("Updating dkaraush/tinyasr repository...\n")
            _ = try? await runProcess(
                executable: git,
                arguments: ["-C", repoDir.path, "pull", "--ff-only"],
                onOutput: onLog
            )
        } else {
            if fm.fileExists(atPath: repoDir.path) {
                try? fm.removeItem(at: repoDir)
            }
            onLog?("Cloning https://github.com/dkaraush/tinyasr...\n")
            _ = try await runProcess(
                executable: git,
                arguments: ["clone", "--depth", "1", Self.tinyASRRepoURL, repoDir.path],
                onOutput: onLog
            )
        }

        // 3. Build libtinyasr.a with --features c-api and link libtinyasr.dylib
        onLog?("Building tinyasr (cargo build --release --features c-api)...\n")
        _ = try await runProcess(
            executable: cargo,
            arguments: ["build", "--release", "--features", "c-api", "--manifest-path", repoDir.appendingPathComponent("Cargo.toml").path],
            onOutput: onLog
        )

        let staticLib = repoDir.appendingPathComponent("target/release/libtinyasr.a")
        let dylibURL = tinyASRLibraryURL(for: config)
        onLog?("Linking native shared library \(dylibURL.lastPathComponent)...\n")
        _ = try await runProcess(
            executable: clang,
            arguments: [
                "-shared",
                "-Wl,-force_load,\(staticLib.path)",
                "-install_name", "@rpath/libtinyasr.dylib",
                "-o", dylibURL.path
            ],
            onOutput: onLog
        )

        // 4. Download & decompress model (.tzf), Silero VAD (.onnx), and tinypar (.tpar)
        let downloads: [(name: String, url: String, dest: URL, optional: Bool)] = [
            (config.tinyASRModel.modelFileName, config.tinyASRModel.downloadURLString, tinyASRModelURL(for: config), false),
            ("silero_vad.onnx", Self.tinyASRVADDownloadURL, tinyASRVADURL(for: config), false),
            ("tinypar.tpar", Self.tinyASRParaDownloadURL, tinyASRParaURL(for: config), true)
        ]

        for item in downloads {
            if fm.fileExists(atPath: item.dest.path),
               let attrs = try? fm.attributesOfItem(atPath: item.dest.path),
               let size = attrs[.size] as? Int, size > 1024 {
                onLog?("Model file already cached: \(item.name)\n")
                continue
            }
            // Prefer local file from cloned repo if present (already gzipped in repo/models/)
            let repoGzPath = repoDir.appendingPathComponent("models/\(item.name).gz").path
            let shellCmd: String
            if fm.fileExists(atPath: repoGzPath) {
                onLog?("Extracting \(item.name) from cloned tinyasr repository...\n")
                shellCmd = "gzip -dc \(shellQuoted(repoGzPath)) > \(shellQuoted(item.dest.path))"
            } else {
                onLog?("Downloading \(item.name) from GitHub...\n")
                shellCmd = "curl -fsSL \(shellQuoted(item.url)) | gzip -dc > \(shellQuoted(item.dest.path))"
            }
            do {
                _ = try await runProcess(executable: "/bin/sh", arguments: ["-c", shellCmd], onOutput: onLog)
            } catch {
                try? fm.removeItem(at: item.dest)
                if !item.optional {
                    throw error
                }
                onLog?("Optional file \(item.name) skipped: \(error.localizedDescription)\n")
            }
        }

        onLog?("TinyASR (\(config.tinyASRModel.rawValue)) is ready for offline STT & live calls.\n")
        return inspectEnvironment(config: config)
    }

    // MARK: - One-Click Local MLX Runtime & Model Installer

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
            onLog?("Downloading local model weights for \(config.mlxModelID)...")
            let backendFlag = config.modelPreset.isParakeet ? "parakeet" : "whisper"
            _ = try await runProcess(
                executable: venvPy.path,
                arguments: [
                    runnerURL.path,
                    "--backend", backendFlag,
                    "--model", config.mlxModelID,
                    "--download-only"
                ],
                onOutput: onLog
            )
        }

        onLog?("Local model \(config.mlxModelID) is ready for offline use.")
        return inspectEnvironment(config: config)
    }

    // MARK: - Transcript Quality Heuristic (for Automatic Parakeet Fallback)

    /// Evaluates whether a TinyASR transcript looks empty, truncated, or garbled enough
    /// to warrant an automatic Parakeet MLX fallback pass. Returns `nil` if quality looks healthy.
    public static func assessLowQualityReason(for result: VoiceTranscriptionResult) -> String? {
        let trimmed = result.text.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            return "TinyASR returned an empty transcript"
        }

        let words = trimmed.split(whereSeparator: { $0.isWhitespace }).map(String.init)
        // Very sparse output on a longer recording (e.g., 1-2 words for > 6 seconds of audio)
        if result.durationSeconds >= 6.0 && words.count <= 2 && trimmed.count < 14 {
            return "Suspiciously sparse transcript (\(words.count) words for \(String(format: "%.1f", result.durationSeconds))s audio)"
        }

        // Detect hallucinated repetition loops (same token repeated >= 5 consecutive times)
        if words.count >= 5 {
            var streak = 1
            var prev = words[0].lowercased()
            for word in words.dropFirst() {
                let norm = word.lowercased().trimmingCharacters(in: .punctuationCharacters)
                if !norm.isEmpty && norm == prev {
                    streak += 1
                    if streak >= 5 {
                        return "Repetitive recognition artifact detected (\"\(norm)\" repeated \(streak)x)"
                    }
                } else {
                    prev = norm
                    streak = 1
                }
            }
        }

        // High ratio of replacement / non-printable characters
        let badChars = trimmed.unicodeScalars.filter { $0 == "\u{FFFD}" }.count
        if badChars > 0 {
            return "Transcript contains invalid UTF-8 replacement glyphs"
        }

        return nil
    }

    // MARK: - Local Voice Transcription Pipeline

    /// Transcribes a user voice message (including Telegram `.ogg`/`.oga`/`.opus`, `.m4a`, `.wav`, `.mp3`)
    /// completely locally on Mac without sending audio to the cloud.
    /// Defaults to TinyASR when configured and ready, with optional automatic or explicit Parakeet MLX fallback.
    public func transcribeAudio(
        at audioURL: URL,
        config: LocalVoiceSTTPluginConfig,
        engineOverride: LocalSTTEngine? = nil
    ) async throws -> VoiceTranscriptionResult {
        guard config.enabled else {
            throw LocalSTTError.pluginDisabled
        }
        guard FileManager.default.fileExists(atPath: audioURL.path) else {
            throw LocalSTTError.audioFileNotFound(audioURL.path)
        }

        let env = inspectEnvironment(config: config)
        guard let ffmpegPath = env.ffmpegPath else {
            throw LocalSTTError.missingFFmpeg
        }

        // Explicit engine override (e.g. agent invoking VOICE_RETRANSCRIBE with Parakeet)
        if let forced = engineOverride {
            guard env.isReady(for: forced) else {
                throw LocalSTTError.engineNotInstalled(forced)
            }
            return try await runEngine(forced, audioURL: audioURL, config: config, env: env, ffmpegPath: ffmpegPath)
        }

        guard env.isReadyToTranscribe else {
            throw LocalSTTError.runtimeNotInstalled
        }

        // Resolve primary engine; if primary isn't installed yet, fall back to whichever engine IS installed.
        let chosenEngine: LocalSTTEngine
        if env.isReady(for: config.primaryEngine) {
            chosenEngine = config.primaryEngine
        } else if env.isTinyASRReady {
            chosenEngine = .tinyASR
        } else if env.isParakeetReady {
            chosenEngine = .parakeetMLX
        } else if env.isWhisperReady {
            chosenEngine = .whisperMLX
        } else {
            throw LocalSTTError.runtimeNotInstalled
        }

        let canFallbackToParakeet = chosenEngine == .tinyASR
            && config.enableParakeetFallback
            && env.isParakeetReady

        do {
            let primaryResult = try await runEngine(chosenEngine, audioURL: audioURL, config: config, env: env, ffmpegPath: ffmpegPath)

            if canFallbackToParakeet,
               config.autoFallbackToParakeetOnLowQuality,
               let lowQualityReason = Self.assessLowQualityReason(for: primaryResult) {
                if let fallbackResult = try? await runEngine(
                    .parakeetMLX,
                    audioURL: audioURL,
                    config: config,
                    env: env,
                    ffmpegPath: ffmpegPath
                ) {
                    let fbText = fallbackResult.text.trimmingCharacters(in: .whitespacesAndNewlines)
                    let primaryText = primaryResult.text.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !fbText.isEmpty && (primaryText.isEmpty || fbText.count >= primaryText.count) {
                        return VoiceTranscriptionResult(
                            text: fallbackResult.text,
                            language: fallbackResult.language ?? primaryResult.language,
                            modelID: fallbackResult.modelID,
                            engine: LocalSTTEngine.parakeetMLX.rawValue,
                            durationSeconds: max(fallbackResult.durationSeconds, primaryResult.durationSeconds),
                            processingSeconds: primaryResult.processingSeconds + fallbackResult.processingSeconds,
                            segments: fallbackResult.segments,
                            usedFallback: true,
                            fallbackReason: lowQualityReason
                        )
                    }
                }
            }

            return primaryResult
        } catch {
            if canFallbackToParakeet {
                let fallbackResult = try await runEngine(
                    .parakeetMLX,
                    audioURL: audioURL,
                    config: config,
                    env: env,
                    ffmpegPath: ffmpegPath
                )
                return VoiceTranscriptionResult(
                    text: fallbackResult.text,
                    language: fallbackResult.language,
                    modelID: fallbackResult.modelID,
                    engine: LocalSTTEngine.parakeetMLX.rawValue,
                    durationSeconds: fallbackResult.durationSeconds,
                    processingSeconds: fallbackResult.processingSeconds,
                    segments: fallbackResult.segments,
                    usedFallback: true,
                    fallbackReason: "TinyASR failed: \(error.localizedDescription)"
                )
            }
            throw error
        }
    }

    private func runEngine(
        _ engine: LocalSTTEngine,
        audioURL: URL,
        config: LocalVoiceSTTPluginConfig,
        env: LocalSTTEnvironmentStatus,
        ffmpegPath: String
    ) async throws -> VoiceTranscriptionResult {
        switch engine {
        case .tinyASR:
            return try await runTinyASR(audioURL: audioURL, config: config, env: env, ffmpegPath: ffmpegPath)
        case .parakeetMLX, .whisperMLX:
            return try await runMLX(engine: engine, audioURL: audioURL, config: config, ffmpegPath: ffmpegPath)
        }
    }

    private func runTinyASR(
        audioURL: URL,
        config: LocalVoiceSTTPluginConfig,
        env: LocalSTTEnvironmentStatus,
        ffmpegPath: String
    ) async throws -> VoiceTranscriptionResult {
        guard let python = env.pythonPath else {
            throw LocalSTTError.missingPythonOrUV
        }
        let fm = FileManager.default
        let runnerURL = tinyASRRunnerScriptURL(for: config)
        try fm.createDirectory(at: runnerURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try generateTinyASRRunnerScript().write(to: runnerURL, atomically: true, encoding: .utf8)

        var args = [
            runnerURL.path,
            "--lib", tinyASRLibraryURL(for: config).path,
            "--model", tinyASRModelURL(for: config).path,
            "--vad", tinyASRVADURL(for: config).path,
            "--model-id", "tinyasr/\(config.tinyASRModel.rawValue)",
            "--audio", audioURL.path,
            "--beam", String(config.tinyASRBeamWidth)
        ]
        let paraURL = tinyASRParaURL(for: config)
        if config.tinyASRUseParagrapher, fm.fileExists(atPath: paraURL.path) {
            args.append(contentsOf: ["--para", paraURL.path])
        }
        if config.languageHint != "auto", !config.languageHint.isEmpty {
            args.append(contentsOf: ["--langs", config.languageHint])
        }

        let output = try await runProcess(
            executable: python,
            arguments: args,
            extraPathDirs: [URL(fileURLWithPath: ffmpegPath).deletingLastPathComponent().path]
        )
        return try decodeRunnerOutput(output)
    }

    private func runMLX(
        engine: LocalSTTEngine,
        audioURL: URL,
        config: LocalVoiceSTTPluginConfig,
        ffmpegPath: String
    ) async throws -> VoiceTranscriptionResult {
        let runnerURL = runnerScriptURL(for: config)
        if !FileManager.default.fileExists(atPath: runnerURL.path) {
            try generateRunnerScript().write(to: runnerURL, atomically: true, encoding: .utf8)
        }

        let isParakeet = engine == .parakeetMLX
        let backendFlag = isParakeet ? "parakeet" : "whisper"
        let modelID: String
        if isParakeet && !config.modelPreset.isParakeet && config.customModelID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            modelID = LocalSTTModelPreset.parakeetTDTv3.rawValue
        } else {
            modelID = config.mlxModelID
        }

        var args = [
            runnerURL.path,
            "--backend", backendFlag,
            "--model", modelID,
            "--audio", audioURL.path,
            "--decoding", config.decodingMode
        ]
        if config.languageHint != "auto", !config.languageHint.isEmpty {
            args.append(contentsOf: ["--language", config.languageHint])
        }

        let output = try await runProcess(
            executable: venvPythonURL(for: config).path,
            arguments: args,
            extraPathDirs: [URL(fileURLWithPath: ffmpegPath).deletingLastPathComponent().path]
        )
        return try decodeRunnerOutput(output)
    }

    private func decodeRunnerOutput(_ output: String) throws -> VoiceTranscriptionResult {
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

    // MARK: - Embedded TinyASR Python ctypes Runner (Zero Dependencies)

    public func generateTinyASRRunnerScript() -> String {
        """
        #!/usr/bin/env python3
        \"\"\"OpenBot TinyASR Local STT Runner (ctypes bridge to dkaraush/tinyasr libtinyasr.dylib).\"\"\"
        import argparse
        import ctypes
        import json
        import os
        import subprocess
        import sys
        import time


        def decode_audio_to_f32_16k(audio_path: str) -> bytes:
            cmd = [
                "ffmpeg",
                "-nostdin",
                "-hide_banner",
                "-loglevel", "error",
                "-i", audio_path,
                "-f", "f32le",
                "-ac", "1",
                "-ar", "16000",
                "pipe:1",
            ]
            proc = subprocess.run(cmd, stdout=subprocess.PIPE, stderr=subprocess.PIPE)
            if proc.returncode != 0:
                err = proc.stderr.decode("utf-8", errors="replace").strip()
                raise RuntimeError(f"ffmpeg decode failed: {err}")
            return proc.stdout


        def join_tinyasr_words(words: list[dict]) -> str:
            parts: list[str] = []
            for w in words:
                token = str(w.get("text") or "")
                if not token:
                    continue
                if token in ("\\n", "\\n\\n"):
                    parts.append(token)
                    continue
                if w.get("join") or not parts or parts[-1].endswith(("\\n", " ")):
                    parts.append(token)
                else:
                    parts.append(" " + token)
            return "".join(parts).strip()


        def main() -> int:
            parser = argparse.ArgumentParser()
            parser.add_argument("--lib", required=True)
            parser.add_argument("--model", required=True)
            parser.add_argument("--vad", required=True)
            parser.add_argument("--para", default=None)
            parser.add_argument("--model-id", default="tinyasr/en-ru-uk")
            parser.add_argument("--audio", required=True)
            parser.add_argument("--langs", default="")
            parser.add_argument("--beam", type=int, default=4)
            args = parser.parse_args()

            lib = ctypes.CDLL(args.lib)
            lib.tinyasr_load.argtypes = [
                ctypes.c_char_p, ctypes.c_size_t,
                ctypes.c_char_p, ctypes.c_size_t,
                ctypes.c_char_p, ctypes.c_size_t,
            ]
            lib.tinyasr_load.restype = ctypes.c_void_p
            lib.tinyasr_set_para.argtypes = [
                ctypes.c_void_p, ctypes.c_char_p, ctypes.c_size_t,
                ctypes.c_char_p, ctypes.c_size_t,
            ]
            lib.tinyasr_set_para.restype = ctypes.c_int
            lib.tinyasr_set_threads.argtypes = [ctypes.c_void_p, ctypes.c_uint32]
            lib.tinyasr_set_threads.restype = None
            lib.tinyasr_free.argtypes = [ctypes.c_void_p]
            lib.tinyasr_free.restype = None

            lib.tinyasr_file_new.argtypes = [
                ctypes.c_void_p, ctypes.POINTER(ctypes.c_float), ctypes.c_size_t,
                ctypes.c_char_p, ctypes.c_uint32,
            ]
            lib.tinyasr_file_new.restype = ctypes.c_void_p
            lib.tinyasr_file_next.argtypes = [ctypes.c_void_p]
            lib.tinyasr_file_next.restype = ctypes.c_char_p
            lib.tinyasr_file_lang.argtypes = [ctypes.c_void_p]
            lib.tinyasr_file_lang.restype = ctypes.c_char_p
            lib.tinyasr_file_free.argtypes = [ctypes.c_void_p]
            lib.tinyasr_file_free.restype = None

            with open(args.model, "rb") as fh:
                asr_bytes = fh.read()
            with open(args.vad, "rb") as fh:
                vad_bytes = fh.read()

            err_buf = ctypes.create_string_buffer(512)
            models = lib.tinyasr_load(asr_bytes, len(asr_bytes), vad_bytes, len(vad_bytes), err_buf, len(err_buf))
            if not models:
                raise RuntimeError(f"tinyasr_load failed: {err_buf.value.decode('utf-8', errors='replace')}")

            try:
                if args.para and os.path.exists(args.para):
                    with open(args.para, "rb") as fh:
                        para_bytes = fh.read()
                    lib.tinyasr_set_para(models, para_bytes, len(para_bytes), err_buf, len(err_buf))

                threads = max(1, min(os.cpu_count() or 4, 8))
                lib.tinyasr_set_threads(models, threads)

                pcm_bytes = decode_audio_to_f32_16k(args.audio)
                num_samples = len(pcm_bytes) // 4
                duration_s = num_samples / 16000.0
                if num_samples == 0:
                    payload = {
                        "text": "",
                        "language": None,
                        "modelID": args.model_id,
                        "engine": "tinyasr",
                        "durationSeconds": 0.0,
                        "processingSeconds": 0.0,
                        "segments": [],
                    }
                    print("OPENBOT_STT_JSON:" + json.dumps(payload, ensure_ascii=False), flush=True)
                    return 0

                pcm_array = (ctypes.c_float * num_samples).from_buffer_copy(pcm_bytes)
                langs_arg = args.langs.encode("utf-8") if args.langs else None

                t0 = time.perf_counter()
                fobj = lib.tinyasr_file_new(models, pcm_array, num_samples, langs_arg, max(0, int(args.beam)))
                if not fobj:
                    raise RuntimeError("tinyasr_file_new returned NULL")

                all_words: list[dict] = []
                detected_lang = None
                try:
                    while True:
                        chunk_ptr = lib.tinyasr_file_next(fobj)
                        if not chunk_ptr:
                            break
                        raw = chunk_ptr.decode("utf-8", errors="replace")
                        parsed = json.loads(raw)
                        if isinstance(parsed, list):
                            all_words.extend(parsed)
                    lang_ptr = lib.tinyasr_file_lang(fobj)
                    if lang_ptr:
                        detected_lang = lang_ptr.decode("utf-8", errors="replace") or None
                finally:
                    lib.tinyasr_file_free(fobj)

                elapsed = time.perf_counter() - t0
                full_text = join_tinyasr_words(all_words)

                segments = []
                if all_words:
                    seg_start = float(all_words[0].get("start", 0.0) or 0.0)
                    seg_end = float(all_words[-1].get("end", duration_s) or duration_s)
                    if full_text:
                        segments.append({"start": seg_start, "end": seg_end, "text": full_text})

                payload = {
                    "text": full_text,
                    "language": detected_lang,
                    "modelID": args.model_id,
                    "engine": "tinyasr",
                    "durationSeconds": duration_s,
                    "processingSeconds": elapsed,
                    "segments": segments,
                }
                print("OPENBOT_STT_JSON:" + json.dumps(payload, ensure_ascii=False), flush=True)
                return 0
            finally:
                lib.tinyasr_free(models)


        if __name__ == "__main__":
            sys.exit(main())
        """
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
                "engine": "parakeet_mlx",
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
                "engine": "whisper_mlx",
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

    private func shellQuoted(_ value: String) -> String {
        "'" + value.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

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
