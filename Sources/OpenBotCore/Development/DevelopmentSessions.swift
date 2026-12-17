import Foundation

@MainActor
public final class DevelopmentSessions {
    public enum Source: Equatable {
        case chiefComposer, residentComposer, ownerTelegram(Int64, String), untrusted

        public var telegramID: Int64? {
            if case .ownerTelegram(let id, _) = self { return id }
            return nil
        }
    }

    private final class Session: Codable {
        enum Phase: String, Codable { case proposed, checking, running, clarification, permission, finished, stopped, interrupted, failed, revoked }
        let key: String
        let request: DevelopmentTask
        let root: String
        var providerID: String?
        var phase: Phase = .proposed
        let identity: String
        var pid: Int32?
        var detail = ""
        var owner: [String]
        var pending: [String] = []
        var autoAnswers = 0
        var telegramID: Int64?
        var reviewInput: String?
        var reviewRequiresConfirmation: Bool?
        var deliveries: [String]?

        init(_ task: DevelopmentTask, root: String) throws {
            identity = try DevelopmentPolicy.identity(root)
            key = String(UUID().uuidString.lowercased().prefix(8))
            self.root = root
            request = task
            owner = [task.task]
        }

        var label: String { "\(key) · \(request.provider.rawValue) · \(root)" }
        var status: String {
            var text = "\(label) · \(phase.rawValue)"
            if let providerID {
                text += "\nSession \(providerID)"
                if request.provider == .codex && phase != .running { text += " · dev \(key) desktop" }
            }
            if phase == .proposed {
                text += "\nMode \(request.mode?.rawValue ?? "workspace-write") · approval \(request.approval ?? "provider default")"
                text += "\nModel \(request.model ?? "default"), effort \(request.effort ?? "default") · \(request.task)"
                text += request.provider == .codex ? "\nProject sandbox, restricted command checks." : "\nProject file tools only. Shell tests unavailable."
                text += "\nConfirm this scoped request using your CLI account and current checkout? dev \(key) approve / dev \(key) deny"
            }
            if !detail.isEmpty { text += "\n" + detail }
            if !pending.isEmpty { text += "\nPending owner instruction: \(pending.joined(separator: "\n"))" }
            return text
        }
    }

    private let file: URL
    private var lock: FileHandle?
    private var sessions: [Session] = []
    private var live: [String: DevelopmentProcess] = [:]
    private var granted: Set<String> = []
    private let executable: (DevelopmentProvider) -> URL?
    private let evaluator: CommandRiskEvaluator
    private let security: () -> CoreSecurityConfig
    private let enabled: () -> Bool
    private var reviews: [String: UUID] = [:]
    private let mode: DevelopmentMode
    public var review: ((DevelopmentReview) async -> DevelopmentReview.Verdict)?
    public var stillOwner: (Int64) -> Bool = { _ in false }
    public var report: ((String, String, Bool) -> Void)?
    public private(set) var routedKey: String?
    public var openDesktop: ((URL) -> Bool)?

    public init(directory: URL, evaluator: CommandRiskEvaluator, security: @escaping () -> CoreSecurityConfig,
                enabled: @escaping () -> Bool, mode: DevelopmentMode = .review, executable: @escaping (DevelopmentProvider) -> URL? = { $0.executable }) {
        file = directory.appendingPathComponent("development.json")
        self.evaluator = evaluator
        self.security = security
        self.mode = mode
        self.enabled = enabled
        self.executable = executable
    }

    private func load() throws {
        if lock != nil { return }
        let fm = FileManager.default
        try fm.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        let fd = open(file.path + ".lock", O_RDWR | O_CREAT | O_NOFOLLOW | O_EXLOCK | O_NONBLOCK, 0o600)
        guard fd >= 0 else { throw DevelopmentFailure("Development sessions are locked. Check other OpenBot instances.") }
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        if fm.fileExists(atPath: file.path) {
            sessions = try JSONDecoder().decode([Session].self, from: Data(contentsOf: file))
            for s in sessions where s.phase == .checking {
                s.phase = .proposed
                s.detail = "Launch check interrupted. Review the instruction before continuing.\n" + (s.reviewInput ?? s.request.task)
            }
            for s in sessions where s.phase == .running {
                s.phase = .interrupted
                s.detail = "Interrupted. Verify the checkout before resuming. No work was replayed."
            }
        }
        lock = handle
    }

    private func save() throws {
        try JSONEncoder().encode(sessions).write(to: file, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
    }

    public func route(_ text: String, source: Source, focused: Bool) -> String? {
        routedKey = nil
        guard source != .untrusted else { return nil }
        if let id = source.telegramID, !stillOwner(id) { return nil }
        guard let (key, command) = DevelopmentCommand.parse(text, focused: focused || source == .residentComposer) else {
            return source == .residentComposer ? DevelopmentCommand.usage : nil
        }
        do {
            try load()
            let delivery: String?
            if case .ownerTelegram(let id, let messageID) = source {
                guard let number = Int64(messageID), number > 0 else { return nil }
                delivery = "\(id):\(number)"
                if sessions.contains(where: { $0.deliveries?.contains("\(id):\(number)") == true }) { return "Already received." }
            } else { delivery = nil }
            switch command {
            case .help(let message): return message
            case .start(var request):
                if mode == .readOnly, request.mode == .workspace { return "Developer is restricted to read-only projects." }
                let requireReview = mode == .review || request.mode == .review
                request.mode = mode == .readOnly || request.mode == .readOnly ? .readOnly : .workspace
                try check(request.task)
                let root = try DevelopmentPolicy.project(request.project).path
                _ = try DevelopmentCLI(request, resume: nil)
                guard executable(request.provider) != nil else { throw DevelopmentFailure("Install \(request.provider.rawValue) CLI first.") }
                if let previous = sessions.first(where: {
                    $0.telegramID == source.telegramID && $0.request.mode == request.mode && $0.request.approval == request.approval
                        && $0.root == root && $0.request.provider == request.provider && $0.request.model == request.model
                        && $0.request.effort == request.effort && $0.request.task == request.task && $0.phase != .revoked
                }) {
                    return "Already recorded. Use its key to continue.\n" + status(previous)
                }
                let s = try Session(request, root: root)
                guard !sessions.contains(where: { $0.key == s.key }) else { throw DevelopmentFailure("Key collision. Try again.") }
                routedKey = s.key
                s.telegramID = source.telegramID
                if let delivery { s.deliveries = [delivery] }
                sessions.insert(s, at: 0)
                try save()
                if !requireReview || review != nil {
                    do { try screen(s, input: request.task, confirm: requireReview) }
                    catch {
                        s.phase = .failed
                        s.detail = error.localizedDescription
                        try save()
                        throw error
                    }
                }
                return status(s)
            default: break
            }
            let matches = sessions.filter {
                (source.telegramID == nil || $0.telegramID == source.telegramID)
                    && (key == nil ? $0.phase != .revoked : $0.key == key)
            }
            guard !matches.isEmpty else { return "No matching development session.\n" + DevelopmentCommand.usage }
            guard matches.count == 1, let s = matches.first else {
                return "Specify dev <key> and the action.\n" + matches.map { status($0) }.joined(separator: "\n\n")
            }
            routedKey = s.key
            if let delivery {
                s.deliveries = (s.deliveries ?? []) + [delivery]
                try save()
            }
            if reviews[s.key] != nil && ![.deny, .stop, .revoke].contains(command) {
                // A constraint received while Decision is checking must reach the first process.
                if case .followUp(let input) = command, let prior = s.reviewInput {
                    try check(input)
                    let combined = prior + "\n" + input
                    try check(combined)
                    let confirm = s.reviewRequiresConfirmation == true
                    reviews[s.key] = nil
                    try screen(s, input: combined, confirm: confirm)
                }
                return status(s)
            }
            switch command {
            case .stop, .deny, .revoke:
                reviews[s.key] = nil
                s.reviewInput = nil
                granted.remove(s.key)
                live[s.key]?.stop()
                s.pending = []
                s.phase = command == .stop && s.phase != .revoked ? .stopped : .revoked
                s.detail = live[s.key] == nil ? "Local grant closed." : "Stopping provider. No further work authorized."
                try save()
            case .desktop:
                guard source.telegramID == nil, key != nil, s.request.provider == .codex, let id = s.providerID,
                      DevelopmentCLI.validID(id, .codex), let url = URL(string: "codex://threads/" + id)
                else { return "Use dev <key> desktop with a confirmed Codex session." }
                guard s.phase != .running, live[s.key] == nil else { return "Wait for the current turn to exit before opening Desktop." }
                return openDesktop?(url) == true ? "Sent thread \(id) to Desktop." : "Codex Desktop handler unavailable."
            case .approve:
                guard s.phase == .proposed else { return s.status }
                try start(s, input: s.reviewInput ?? s.request.task)
            case .followUp(let input):
                try check(input)
                guard s.phase != .proposed, s.phase != .revoked, s.phase != .permission else { return s.status }
                guard s.owner.last != input, !s.pending.contains(input) else { return "Already received.\n" + s.status }
                if s.phase == .running {
                    s.pending.append(input)
                    try save()
                    if s.providerID != nil { live[s.key]?.stop() }
                    return "Steering queued for the same provider ID.\n" + s.status
                }
                guard granted.contains(s.key) || ((mode != .review || key != nil) && s.phase == .clarification) else { return "Use dev \(s.key) resume to restore the original scope first." }
                try screen(s, input: input)
            case .resume:
                guard s.phase != .running, s.phase != .revoked, s.phase != .proposed else { return s.status }
                guard s.phase != .clarification else { return "Use dev \(s.key) answer <decision>.\n" + s.status }
                guard mode != .review || key != nil || granted.contains(s.key) else { return "Confirm the same scope with dev \(s.key) resume.\n" + s.status }
                if !s.pending.isEmpty {
                    try screen(s, input: s.pending.joined(separator: "\n"))
                } else {
                    try screen(s, input: "Continue the original task. No additional permissions granted.")
                }
            default: break
            }
            return status(s)
        } catch { return "Developer · \(error.localizedDescription)" }
    }

    public func revokeUnverifiedSources() {
        for s in sessions where s.telegramID.map(stillOwner) == false {
            granted.remove(s.key)
            reviews[s.key] = nil
            live[s.key]?.stop()
            s.pending = []
            s.reviewInput = nil
            s.phase = .revoked
            s.detail = "Owner identity changed."
        }
        if lock != nil { try? save() }
    }

    public func interruptAll(revoke: Bool) {
        granted.removeAll()
        reviews.removeAll()
        for s in sessions where live[s.key] != nil || (revoke && s.phase != .revoked) {
            live[s.key]?.stop()
            s.pending = []
            s.phase = revoke ? .revoked : .interrupted
            s.detail = revoke ? "Development disabled." : "Interrupted during app shutdown."
        }
        if lock != nil { try? save() }
    }

    private func status(_ session: Session) -> String {
        reviews[session.key] == nil ? session.status : session.label + " · Checking launch scope…"
    }

    private func screen(_ s: Session, input: String, confirm: Bool = false) throws {
        if mode == .readOnly && s.request.mode != .readOnly {
            throw DevelopmentFailure("Developer is restricted to read-only projects. Start a read-only session.")
        }
        guard s.phase == .proposed || s.phase == .checking || s.providerID != nil else {
            throw DevelopmentFailure("No provider ID was confirmed. No automatic retry.")
        }
        if DevelopmentPolicy.suspectedInjection(input) {
            s.phase = .proposed
            s.reviewInput = input
            s.detail = "Possible injected instruction. Confirm the exact task or deny it.\n" + input
            try save()
            return
        }
        guard let review else {
            if !confirm { try start(s, input: input) }
            return
        }
        let cli = try DevelopmentCLI(s.request, resume: s.providerID)
        let check = DevelopmentReview(provider: s.request.provider, arguments: cli.arguments, directory: s.root,
                                      ownerBrief: s.request.task, instruction: input)
        s.phase = .checking
        s.reviewInput = input
        s.reviewRequiresConfirmation = confirm
        try save()
        let ticket = UUID()
        reviews[s.key] = ticket
        Task { [weak self] in
            let verdict = await review(check)
            guard let self, self.reviews[s.key] == ticket else { return }
            self.reviews[s.key] = nil
            do {
                guard self.enabled(), s.telegramID.map(self.stillOwner) ?? true else {
                    throw DevelopmentFailure("Developer access changed. Request cancelled.")
                }
                switch verdict {
                case .allow where confirm:
                    s.phase = .proposed
                    s.detail = input == s.request.task ? "" : input
                case .allow: try self.start(s, input: input)
                case .confirm:
                    s.phase = .proposed
                    s.reviewInput = input
                    s.detail = "Decision could not verify the launch. Review this instruction.\n" + input
                case .block:
                    s.phase = .revoked
                    s.detail = "Decision blocked the launch. No process started."
                }
                try self.save()
            } catch {
                self.live[s.key]?.stop()
                s.phase = .failed
                s.detail = error.localizedDescription
                try? self.save()
            }
            self.report?(s.key, s.status, s.phase != .running)
        }
    }

    private func check(_ input: String) throws {
        guard enabled() else { throw DevelopmentFailure("Development skills are disabled.") }
        try DevelopmentPolicy.validate(input, evaluator: evaluator, security: security())
    }

    private func start(_ s: Session, input: String, automatic: Bool = false) throws {
        guard s.telegramID.map(stillOwner) ?? true else { throw DevelopmentFailure("Owner identity changed.") }
        try check(s.request.task)
        if !automatic { try check(input) }
        guard !input.lowercased().hasPrefix("/goal") else { throw DevelopmentFailure("Goal is unavailable in this CLI adapter.") }
        guard !automatic || granted.contains(s.key) else { throw DevelopmentFailure("Session access revoked.") }
        guard mode != .readOnly || s.request.mode == .readOnly else {
            throw DevelopmentFailure("Developer is restricted to read-only projects.")
        }
        guard s.phase == .proposed || s.phase == .checking || s.providerID != nil else {
            throw DevelopmentFailure("No provider ID was confirmed. Review the project before creating a new task. No automatic retry.")
        }
        let project = try DevelopmentPolicy.project(s.root)
        guard project.path == s.root, try DevelopmentPolicy.identity(s.root) == s.identity, !DevelopmentPolicy.overlaps(file.path, s.root) else {
            throw DevelopmentFailure("Project location changed or contains private state.")
        }
        for other in sessions where DevelopmentPolicy.overlaps(other.root, s.root) {
            if live[other.key] != nil || (other.pid.map { $0 > 1 && (kill($0, 0) == 0 || errno == EPERM) } ?? false) {
                throw DevelopmentFailure("Checkout busy (\(other.key)). Wait for it to exit or use a separate checkout.")
            }
        }
        guard let binary = executable(s.request.provider) else { throw DevelopmentFailure("CLI not installed.") }
        let cli = try DevelopmentCLI(s.request, resume: s.providerID)
        let process = DevelopmentProcess()
        if !automatic { s.autoAnswers = 0 }
        if !automatic && s.owner.last != input { s.owner.append(input) }
        let context = s.owner.dropFirst().suffix(6).joined(separator: "\n")
        let prompt = """
        \(DevelopmentSkills.developer.instructions)
        Owner brief: \(s.request.task)
        Same-session owner constraints and decisions: \(context)
        \(automatic ? "Developer guidance within the original scope" : "Current owner instruction"): \(input)
        """
        s.reviewInput = nil
        s.phase = .running
        s.detail = "Starting local CLI…"
        s.pending = []
        s.pid = nil
        do {
            // Reserve before spawn. Never automatically repeat a launch after a crash.
            try save()
            let output = try process.run(executable: binary, directory: project, cli: cli, input: prompt)
            live[s.key] = process
            s.pid = process.pid
            try save()
            granted.insert(s.key)
            Task { [weak self] in
                await self?.consume(output, session: s, cli: cli, process: process)
            }
        } catch {
            process.stop()
            live[s.key] = nil
            granted.remove(s.key)
            s.phase = .failed
            s.detail = error.localizedDescription
            try? save()
            throw error
        }
    }

    private func consume(_ output: AsyncStream<DevelopmentProcess.Output>, session s: Session,
                         cli: DevelopmentCLI, process: DevelopmentProcess) async {
        var answer = "", diagnostic = ""
        var failure: String?, permission: String?
        var code: Int32 = -1
        for await event in output {
            guard live[s.key] === process else { return }
            if case .exit(let status) = event { code = status; break }
            guard s.phase == .running else { continue }
            if !enabled() || !(s.telegramID.map(stillOwner) ?? true) {
                process.stop()
                granted.remove(s.key)
                s.phase = .revoked
                continue
            }
            switch event {
            case .diagnostic(let line):
                if line.contains("permission requested:") { permission = "Provider rejected a permission request." }
                diagnostic = String((diagnostic + "\n" + line).suffix(2000))
            case .line(let line):
                for item in cli.events(line) {
                    switch item {
                    case .session(let id):
                        if let previous = s.providerID {
                            if previous != id { failure = "Provider returned a different session ID."; process.stop() }
                            continue
                        }
                        s.providerID = id
                        if !s.pending.isEmpty { process.stop() }
                        s.detail = "Connected."
                    case .progress(let detail): s.detail = String(AgentRuntimeLogger.redactSecrets(in: detail).prefix(250))
                    case .message(let text): answer = String(AgentRuntimeLogger.redactSecrets(in: text).prefix(10000)); continue
                    case .error(let reason): failure = DevelopmentCLI.failure(reason); continue
                    case .permission(let reason): permission = reason; process.stop(); continue
                    }
                    do { try save() } catch { process.stop(); failure = "Cannot persist session state." }
                    report?(s.key, s.status, false)
                }
            default: break
            }
        }
        live[s.key] = nil
        s.pid = nil
        do {
            if s.phase != .running {
                s.detail = "Provider exited. Local grant closed."
            } else if let permission {
                block(s, reason: permission)
            } else if let failure {
                s.phase = .failed
                s.detail = failure
            } else if !s.pending.isEmpty && s.providerID != nil {
                let next = s.pending.joined(separator: "\n")
                s.pending = []
                s.phase = .interrupted
                try screen(s, input: next)
            } else if code != 0 || s.providerID == nil || answer.isEmpty {
                s.phase = .failed
                let reason = diagnostic.trimmingCharacters(in: .whitespacesAndNewlines)
                s.detail = "CLI exit \(code). " + (reason.isEmpty ? "Missing session ID or final response." : DevelopmentCLI.failure(reason))
            } else {
                try finish(s, reply: DevelopmentReply.parse(answer))
            }
            try save()
        } catch {
            live[s.key]?.stop()
            s.phase = .failed
            s.detail = error.localizedDescription
            try? save()
        }
        report?(s.key, status(s), reviews[s.key] == nil && s.phase != .running)
    }

    private func block(_ s: Session, reason: String) {
        granted.remove(s.key)
        s.phase = .permission
        s.detail = "Permission blocked. No extra access. Resume within original scope or deny.\n" + String(reason.prefix(500))
    }

    private func finish(_ s: Session, reply: DevelopmentReply) throws {
        switch reply {
        case .result(let text):
            s.phase = .finished
            s.detail = text
        case .permission(let reason): block(s, reason: reason)
        case .clarification(let text):
            s.phase = .clarification
            s.detail = "Owner decision needed · dev \(s.key) answer <decision>\n" + text
        case .question(let text, let topic):
            let resolution = DevelopmentReply.resolve(text, topic: topic, project: URL(fileURLWithPath: s.root), owner: s.owner)
            if case .result(let guidance) = resolution {
                guard s.autoAnswers < 2 else { try finish(s, reply: .clarification(text)); return }
                s.autoAnswers += 1
                try start(s, input: guidance, automatic: true)
                s.detail = "Developer answered: " + guidance
            } else { try finish(s, reply: resolution) }
        }
    }
}
