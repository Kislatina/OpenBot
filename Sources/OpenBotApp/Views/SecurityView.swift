import OpenBotCore
import SwiftUI

struct SecurityView: View {
    @Environment(AppState.self) private var state
    @State private var showDisableConfirmAlert: Bool = false

    var body: some View {
        @Bindable var bindable = state

        Form {
            Section {
                HStack(spacing: 12) {
                    Image(systemName: "shield.lefthalf.filled")
                        .font(.title2)
                        .foregroundStyle(state.config.security.commandRiskCheckEnabled ? .green : .red)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Built-in Core Module (Not a Plugin)")
                            .font(.headline)
                        Text("Evaluates the risk of every terminal command before running it on your Mac. It cannot be removed like a plugin, but can be temporarily disabled with confirmation.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                .padding(.vertical, 4)

                Toggle(
                    "Check risk of every terminal command",
                    isOn: Binding(
                        get: { state.config.security.commandRiskCheckEnabled },
                        set: { newValue in
                            if !newValue {
                                showDisableConfirmAlert = true
                            } else {
                                state.config.security.commandRiskCheckEnabled = true
                                state.saveConfig()
                                state.evaluateTestCommandLocally()
                            }
                        }
                    )
                )

                Toggle("Additional LLM command audit (via risk evaluation model)", isOn: $bindable.config.security.useLLMRiskEvaluator)
                    .disabled(!state.config.security.commandRiskCheckEnabled)

                Toggle("Auto-approve strictly safe read-only commands (ls, pwd, git status)", isOn: $bindable.config.security.autoApproveSafeReadOnly)
                    .disabled(!state.config.security.commandRiskCheckEnabled)
                    .onChange(of: state.config.security.autoApproveSafeReadOnly) { _, _ in
                        state.evaluateTestCommandLocally()
                    }
            } header: {
                Text("Local Terminal & Desktop Action Protection")
            }

            Section("What the Decision Model Controls (\(state.config.ai.riskEvaluatorModel))") {
                Toggle("Terminal commands directly on Mac", isOn: $bindable.config.decisionModel.useForCommandRisk)
                Toggle("File modifications and deletions on Mac", isOn: $bindable.config.decisionModel.useForHostFileChanges)
                Toggle("macOS app and system control", isOn: $bindable.config.decisionModel.useForHostAppControl)
                Toggle("Logins, 2FA, passwords, and payments (human takeover)", isOn: $bindable.config.decisionModel.useForCredentialsAndLogins)
                Toggle("External messages, calls, and posts", isOn: $bindable.config.decisionModel.useForProactiveRouting)
                Toggle("Sensitive actions and browser in Linux VM", isOn: $bindable.config.decisionModel.useForVMActions)
            }
            .disabled(!state.config.security.commandRiskCheckEnabled)

            Section("Interactive Decision Guard Tester (Mac & Linux VM)") {
                Picker("Agent action category", selection: $bindable.testActionCategory) {
                    ForEach(AgentActionCategory.allCases) { cat in
                        Text(cat.displayName).tag(cat)
                    }
                }

                HStack {
                    TextField("Describe an agent action or command", text: $bindable.testCommandInput)
                        .textFieldStyle(.roundedBorder)
                        .font(.system(.body, design: .monospaced))
                        .onChange(of: state.testCommandInput) { _, _ in
                            state.evaluateTestCommandLocally()
                        }

                    Button("Heuristic") {
                        state.evaluateTestCommandLocally()
                    }
                    .buttonStyle(.glass)

                    Button("Decision Audit") {
                        Task { await state.evaluateTestCommandWithLLM() }
                    }
                    .buttonStyle(.glassProminent)
                    .disabled(state.isEvaluatingRisk)
                }

                if state.isEvaluatingRisk {
                    ProgressView("Decision model is evaluating risk and verdict...")
                        .controlSize(.small)
                } else if let result = state.latestRiskAssessment {
                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            Text(result.level.displayName)
                                .font(.subheadline.weight(.semibold))
                                .padding(.horizontal, 10)
                                .padding(.vertical, 4)
                                .background(riskColor(result.level).opacity(0.18), in: Capsule())
                                .foregroundStyle(riskColor(result.level))

                            Text(result.verdict.displayName)
                                .font(.caption.weight(.medium))
                                .padding(.horizontal, 8)
                                .padding(.vertical, 3)
                                .background(.quaternary, in: Capsule())

                            Spacer()

                            Text(result.evaluatedByLLM ? "Heuristic + Decision API" : "Local Heuristic")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }

                        Text(result.summary)
                            .font(.callout)

                        if result.verdict == .handoverToHuman {
                            Button("Take Over Linux VM Control") {
                                state.selectedSection = .agentVM
                                state.takeOverVMControl(reason: "Login / 2FA required per Decision Guard")
                            }
                            .buttonStyle(.glassProminent)
                        }
                    }
                    .padding(12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(.background.secondary, in: RoundedRectangle(cornerRadius: 10))
                }
            }
        }
        .formStyle(.grouped)
        .alert("Disable command risk checking?", isPresented: $showDisableConfirmAlert) {
            Button("Cancel", role: .cancel) {}
            Button("Disable at My Own Risk", role: .destructive) {
                state.config.security.commandRiskCheckEnabled = false
                state.saveConfig()
                state.evaluateTestCommandLocally()
            }
        } message: {
            Text("Without risk checking, the agent will be able to execute terminal commands without prior threat evaluation. Are you sure?")
        }
    }

    private func riskColor(_ level: CommandRiskLevel) -> Color {
        switch level {
        case .safe: .green
        case .low: .blue
        case .medium: .orange
        case .high: .red
        case .critical: .purple
        }
    }
}
