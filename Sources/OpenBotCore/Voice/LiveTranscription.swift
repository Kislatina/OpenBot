import Darwin
import Foundation

public struct LiveTranscript: Equatable, Sendable {
    public private(set) var confirmed = ""
    public private(set) var pending = ""
    public var text: String { confirmed + pending }

    private struct Word: Decodable {
        let text: String
        let join: Bool?
    }

    private struct Event: Decodable {
        let type: String
        let words, open, tail: [Word]?
    }

    private func append(_ words: [Word], to prefix: String) -> String {
        var result = prefix
        for word in words where !word.text.isEmpty {
            if word.join != true, result.last?.isWhitespace == false, word.text.first?.isWhitespace == false {
                result += " "
            }
            result += word.text
        }
        return result
    }

    mutating func apply(_ data: Data, final: Bool = false) throws {
        for event in try JSONDecoder().decode([Event].self, from: data) {
            switch event.type {
            case "commit", "replace":
                confirmed = append(event.words ?? [], to: event.type == "replace" ? "" : confirmed)
                pending = ""
            case "partial":
                let full = append((event.open ?? []) + (event.tail ?? []), to: confirmed)
                pending = String(full.dropFirst(confirmed.count))
            default: break
            }
        }
        if final { pending = "" }
    }
}

public struct DictationError: LocalizedError, Sendable {
    public let errorDescription: String?
    public init(_ message: String) { errorDescription = message }
}

/// Single consumer only. The session owns its model, and JSON is borrowed until the next call.
public final class LiveTranscription {
    private typealias Handle = UnsafeMutableRawPointer
    private typealias Load = @convention(c) (UnsafeRawPointer?, Int, UnsafeRawPointer?, Int, UnsafeMutablePointer<CChar>, Int) -> Handle?
    private typealias Create = @convention(c) (Handle, UnsafePointer<CChar>?, UnsafePointer<CChar>?, UnsafeRawPointer?, UInt32, Int32) -> Handle?
    private typealias Release = @convention(c) (Handle) -> Void
    private typealias Push = @convention(c) (Handle, UnsafePointer<Float>?, Int) -> UnsafePointer<CChar>?
    private typealias Finish = @convention(c) (Handle) -> UnsafePointer<CChar>?

    private let library, model, session: Handle
    private let freeModel, freeSession: Release
    private let push: Push
    private let finishSession: Finish
    private var transcript = LiveTranscript()

    public init(config: LocalVoiceSTTPluginConfig) throws {
        guard config.enabled else { throw LocalSTTError.pluginDisabled }
        let plugin = LocalVoiceSTTPlugin()
        guard let lib = dlopen(plugin.tinyASRLibraryURL(for: config).path, RTLD_LOCAL | RTLD_NOW) else {
            throw DictationError("Install TinyASR in Voice (STT) to use live dictation.")
        }
        var loaded: Handle?
        do {
            func symbol<T>(_ name: String, _ type: T.Type) throws -> T {
                guard let address = dlsym(lib, name) else {
                    throw DictationError("Update TinyASR in Voice (STT) to enable streaming.")
                }
                return unsafeBitCast(address, to: T.self)
            }
            let version = try symbol("tinyasr_version", (@convention(c) () -> UInt32).self)
            guard (8...9).contains(version()) else { throw DictationError("Live dictation requires TinyASR API version 8 or 9.") }
            let load = try symbol("tinyasr_load", Load.self)
            let create = try symbol("tinyasr_session_new", Create.self)
            freeModel = try symbol("tinyasr_free", Release.self)
            freeSession = try symbol("tinyasr_session_free", Release.self)
            push = try symbol("tinyasr_session_push", Push.self)
            finishSession = try symbol("tinyasr_session_finish", Finish.self)
            let threads = try symbol("tinyasr_set_threads", (@convention(c) (Handle, UInt32) -> Void).self)
            let asr = try Data(contentsOf: plugin.tinyASRModelURL(for: config), options: .mappedIfSafe)
            let vad = try Data(contentsOf: plugin.tinyASRVADURL(for: config), options: .mappedIfSafe)
            var error = [CChar](repeating: 0, count: 512)
            loaded = asr.withUnsafeBytes { a in
                vad.withUnsafeBytes { v in load(a.baseAddress, a.count, v.baseAddress, v.count, &error, 512) }
            }
            guard let m = loaded else { throw DictationError(error.withUnsafeBufferPointer { String(cString: $0.baseAddress!) }) }
            threads(m, 4)
            let languages = config.languageHint == "auto" ? "" : config.languageHint
            let start = Locale.current.language.languageCode?.identifier ?? ""
            guard let stream = create(m, languages, start, nil, UInt32(config.tinyASRBeamWidth), 0) else {
                throw DictationError("TinyASR could not start a live session.")
            }
            library = lib
            model = m
            session = stream
        } catch {
            if let loaded, let release = dlsym(lib, "tinyasr_free") {
                unsafeBitCast(release, to: Release.self)(loaded)
            }
            dlclose(lib)
            throw error
        }
    }

    deinit {
        freeSession(session)
        freeModel(model)
        dlclose(library)
    }

    public func consume(_ mono16k: [Float]) throws -> LiveTranscript {
        try decode(push(session, mono16k, mono16k.count), final: false)
    }

    public func finish() throws -> LiveTranscript {
        try decode(finishSession(session), final: true)
    }

    private func decode(_ json: UnsafePointer<CChar>?, final: Bool) throws -> LiveTranscript {
        guard let json else { throw DictationError("TinyASR stopped responding.") }
        try transcript.apply(Data(bytes: json, count: strlen(json)), final: final)
        return transcript
    }
}
