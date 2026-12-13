import AppKit
import OpenBotCore
import SwiftUI

@Observable @MainActor
final class ChatGPTConnection {
    let client = ChatGPTClient()
    private(set) var account: ChatGPTAccount?
    private(set) var status: String?
    private(set) var busy = false
    private(set) var loggingIn = false
    private var operation: Task<Void, Never>?
    var enabled = UserDefaults.standard.bool(forKey: "chatGPTMainChat") {
        didSet { UserDefaults.standard.set(enabled, forKey: "chatGPTMainChat") }
    }

    func refresh() {
#if !OPENBOT_UI_REVIEW
        start { try await self.client.account() }
#endif
    }

    func login() {
#if OPENBOT_UI_REVIEW
        status = "Account access is disabled in UI Review."
#else
        guard !busy else { return }
        loggingIn = true
        start {
            let result = try await self.client.login { url in
                Task { @MainActor in NSWorkspace.shared.open(url) }
            }
            self.enabled = true
            return result
        }
#endif
    }

    func cancel() { operation?.cancel() }

    func logout() {
#if !OPENBOT_UI_REVIEW
        start {
            try await self.client.logout()
            self.enabled = false
            return nil
        }
#endif
    }

    private func start(_ action: @escaping @MainActor () async throws -> ChatGPTAccount?) {
        guard !busy else { return }
        busy = true
        status = nil
        operation = Task {
            defer { busy = false; loggingIn = false; operation = nil }
            do { account = try await action() }
            catch is CancellationError { return }
            catch { status = error.localizedDescription }
        }
    }
}

struct ChatGPTSettings: View {
    @Environment(AppState.self) private var state
    var body: some View {
        @Bindable var connection = state.chatGPT
        OBSection("ChatGPT for main chat", footer: "Uses the Codex allowance of your ChatGPT account. Main chat context, images and tool results are sent to ChatGPT. Specialists, Telegram, background work and Decision keep their own routing.") {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    VStack(alignment: .leading, spacing: 4) {
                        if let account = connection.account {
                            Text(account.email ?? "ChatGPT").fontWeight(.medium)
                            Text("ChatGPT \(account.plan.capitalized) · Codex usage").foregroundStyle(.secondary)
                        } else {
                            Text(connection.loggingIn ? "Finish signing in in your browser" : "Connect your ChatGPT account")
                            Text("Requires the Codex CLI. Signing in selects ChatGPT for main chat.")
                                .foregroundStyle(.secondary).font(.caption)
                        }
                    }
                    Spacer()
                    if connection.busy { ProgressView().controlSize(.small) }
                    if connection.loggingIn {
                        Button("Cancel") { connection.cancel() }
                    } else {
                        Button("Refresh", systemImage: "arrow.clockwise") { connection.refresh() }
                            .labelStyle(.iconOnly).disabled(connection.busy)
                        Button(connection.account == nil ? "Sign In" : "Sign Out") {
                            if connection.account == nil { connection.login() } else { connection.logout() }
                        }.disabled(connection.busy || state.isDirectChatResponding)
                    }
                }
                if let account = connection.account {
                    ForEach(account.windows.indices, id: \.self) { i in
                        let window = account.windows[i]
                        VStack(alignment: .leading, spacing: 5) {
                            HStack {
                                Text("\(windowTitle(window.windowDurationMins)) · \(window.usedPercent)% used")
                                Spacer()
                                if let reset = window.resetsAt {
                                    Text("Resets \(Date(timeIntervalSince1970: reset).formatted(date: .abbreviated, time: .shortened))")
                                        .foregroundStyle(.secondary)
                                }
                            }.font(.caption)
                            ProgressView(value: Double(min(100, max(0, window.usedPercent))), total: 100)
                        }
                    }
                    if account.windows.isEmpty {
                        Text(account.limitsError ?? "No rate limits reported for this account.").foregroundStyle(.secondary)
                    }
                }
                if let status = connection.status {
                    Text(status).foregroundStyle(.orange).textSelection(.enabled)
                }
                Toggle("Use ChatGPT for main chat", isOn: $connection.enabled)
                    .toggleStyle(.switch).controlSize(.small)
                    .disabled(state.isDirectChatResponding || (connection.account == nil && !connection.enabled))
            }.padding(16)
        }
        .onAppear { connection.refresh() }
    }

    private func windowTitle(_ minutes: Int?) -> String {
        guard let minutes, minutes > 0 else { return "Usage" }
        return Duration.seconds(minutes * 60).formatted(.units(allowed: [.days, .hours, .minutes], width: .abbreviated))
    }
}
