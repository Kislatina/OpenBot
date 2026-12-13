import OpenBotCore
import SwiftUI

struct SecurityView: View {
    @Environment(AppState.self) private var state
    @Environment(\.colorScheme) private var scheme
    @State private var showDisableConfirmAlert: Bool = false

    var body: some View {
        OBPageContainer(pageID: state.settingsPane) {
            OBPageHeader(
                title: "Security",
                subtitle: SidebarSection.security.subtitle,
                icon: "shield.lefthalf.filled"
            ) {
                OBStatusBadge(
                    text: state.config.security.commandRiskCheckEnabled ? "Guard Active" : "Guard Disabled",
                    color: state.config.security.commandRiskCheckEnabled ? OBColor.positive : OBColor.critical
                )
            }

            switch state.settingsPane {
            case .permissions: actionPermissionsSection
            case .coverage: decisionCoverageSection
            case .check: riskTesterSection
            default: coreProtectionSection
            }
        }
        .alert("Disable command risk checking?", isPresented: $showDisableConfirmAlert) {
            Button("Cancel", role: .cancel) {}
            Button("Disable at My Own Risk", role: .destructive) {
                state.config.security.commandRiskCheckEnabled = false
                state.savePreference(\.security.commandRiskCheckEnabled)
                state.evaluateTestCommandLocally()
            }
        } message: {
            Text("Without risk checking, the agent can execute terminal commands without prior threat evaluation. Are you sure?")
        }
    }

    // MARK: - Core Protection Module

    private var coreProtectionSection: some View {
        @Bindable var bindable = state
        return OBSection(
            "Local Terminal & Desktop Action Protection",
            trailing: {
                OBTag(text: "Core Module")
            }
        ) {
            HStack(alignment: .top, spacing: 12) {
                OBImage(name: "shield.lefthalf.filled", size: 18)
                    .font(.system(size: 18, weight: .medium))
                    .foregroundStyle(state.config.security.commandRiskCheckEnabled ? OBColor.positive : OBColor.critical)
                    .padding(.top, 1)
                    .accessibilityHidden(true)

                VStack(alignment: .leading, spacing: 3) {
                    Text("Built-in Core Protection (Not a Removable Plugin)")
                        .font(.system(size: 13, weight: .semibold))
                    Text("Evaluates the risk of every terminal command before execution on this Mac. It can only be paused temporarily after explicit confirmation.")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                        .lineSpacing(2)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(16)

            OBDivider()

            OBRow(
                title: "Check Risk of Every Terminal Command",
                subtitle: "Runs local heuristics and policy rules prior to shell execution"
            ) {
                Toggle(
                    "Check risk of every terminal command",
                    isOn: Binding(
                        get: { state.config.security.commandRiskCheckEnabled },
                        set: { newValue in
                            if !newValue {
                                showDisableConfirmAlert = true
                            } else {
                                state.config.security.commandRiskCheckEnabled = true
                                state.savePreference(\.security.commandRiskCheckEnabled)
                                state.evaluateTestCommandLocally()
                            }
                        }
                    )
                )
                .toggleStyle(.switch)
                .labelsHidden()
            }

            OBDivider()

            OBRow(
                title: "Additional LLM Command Audit",
                subtitle: "Escalates ambiguous or elevated commands to the Decision Model"
            ) {
                Toggle("Additional LLM command audit", isOn: $bindable.config.security.useLLMRiskEvaluator)
                    .toggleStyle(.switch)
                    .labelsHidden()
                    .disabled(!state.config.security.commandRiskCheckEnabled)
            }

            OBDivider()

            OBRow(
                title: "Auto-Approve Strictly Safe Read-Only Commands",
                subtitle: "Allows commands such as ls, pwd, and git status without friction"
            ) {
                Toggle("Auto-approve safe read-only commands", isOn: $bindable.config.security.autoApproveSafeReadOnly)
                    .toggleStyle(.switch)
                    .labelsHidden()
                    .disabled(!state.config.security.commandRiskCheckEnabled)
                    .onChange(of: state.config.security.autoApproveSafeReadOnly) { _, _ in
                        state.evaluateTestCommandLocally()
                    }
            }
        }
    }

    // MARK: - Decision Model Coverage

    private var decisionCoverageSection: some View {
        @Bindable var bindable = state
        return OBSection(
            "Decision Model Coverage",
            trailing: {
                OBTag(text: state.config.ai.riskEvaluatorModel, monospaced: true)
            }
        ) {
            policyRow("Terminal commands directly on Mac", isOn: $bindable.config.decisionModel.useForCommandRisk)
            OBDivider()
            policyRow("File modifications and deletions on Mac", isOn: $bindable.config.decisionModel.useForHostFileChanges)
            OBDivider()
            policyRow("macOS app and system control", isOn: $bindable.config.decisionModel.useForHostAppControl)
            OBDivider()
            policyRow("Logins, 2FA, passwords, and payments (human takeover)", isOn: $bindable.config.decisionModel.useForCredentialsAndLogins)
            OBDivider()
            policyRow("External messages, calls, and posts", isOn: $bindable.config.decisionModel.useForProactiveRouting)
            OBDivider()
            policyRow("Sensitive actions and browser in Linux VM", isOn: $bindable.config.decisionModel.useForVMActions)
            OBDivider()
            policyRow("External guest Telegram chat guard (anti-injection & exfiltration)", isOn: $bindable.config.decisionModel.useForGuestGuard)
        }
        .disabled(!state.config.security.commandRiskCheckEnabled)
        .opacity(state.config.security.commandRiskCheckEnabled ? 1.0 : 0.55)
    }

    private func policyRow(_ title: String, isOn: Binding<Bool>) -> some View {
        OBRow(title: title) {
            Toggle(title, isOn: isOn)
                .toggleStyle(.switch)
                .labelsHidden()
        }
    }

    // MARK: - Interactive Risk Tester

    private var riskTesterSection: some View {
        @Bindable var bindable = state
        return OBSection("Test a Mac or Linux command") {
            OBRow(title: "Agent Action Category") {
                Picker("Agent action category", selection: $bindable.testActionCategory) {
                    ForEach(AgentActionCategory.allCases) { cat in
                        Text(cat.displayName).tag(cat)
                    }
                }
                .labelsHidden()
                .frame(width: 260)
            }

            OBDivider()

            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 8) {
                    TextField("Describe an agent action or shell command...", text: $bindable.testCommandInput)
                        .textFieldStyle(.roundedBorder)
                        .font(.system(size: 12.5, design: .monospaced))
                        .onChange(of: state.testCommandInput) { _, _ in
                            state.evaluateTestCommandLocally()
                        }

                    Button("Heuristic") {
                        state.evaluateTestCommandLocally()
                    }
                    .buttonStyle(.bordered)

                    Button {
                        Task { await state.evaluateTestCommandWithLLM() }
                    } label: {
                        if state.isEvaluatingRisk {
                            HStack(spacing: 6) {
                                ProgressView().controlSize(.small)
                                Text("Evaluating")
                            }
                        } else {
                            Text("Decision Audit")
                        }
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(state.isEvaluatingRisk)
                }

                if let result = state.latestRiskAssessment {
                    VStack(alignment: .leading, spacing: 10) {
                        HStack(spacing: 8) {
                            OBTag(
                                text: result.level.displayName,
                                tint: riskColor(result.level)
                            )

                            OBTag(text: result.verdict.displayName)

                            Spacer()

                            Text(result.evaluatedByLLM ? "Heuristic + Decision API" : "Local Heuristic")
                                .font(.system(size: 11))
                                .foregroundStyle(.secondary)
                        }

                        Text(result.summary)
                            .font(.system(size: 12.5))
                            .lineSpacing(2)
                            .fixedSize(horizontal: false, vertical: true)

                        if result.verdict == .handoverToHuman {
                            Button("Take Over Linux VM Control") {
                                state.navigate(to: SettingsDestination(section: .agentVM, pane: .desktop))
                                state.takeOverVMControl(reason: "Login / 2FA required per Decision Guard")
                            }
                            .buttonStyle(.borderedProminent)
                        }
                    }
                    .padding(12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(
                        RoundedRectangle(cornerRadius: OBRadius.control, style: .continuous)
                            .fill(OBColor.surfaceSubtle(scheme))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: OBRadius.control, style: .continuous)
                            .strokeBorder(OBColor.border(scheme), lineWidth: 1)
                    )
                }
            }
            .padding(16)
        }
    }

    private var actionPermissionsSection: some View {
        OBSection(
            "Approval presets",
            footer: "Choose how autonomous OpenBot should be for routine manager actions (cron loops, skills, Companion tuning) and manage permanent 'Approve Always' rules. Critical destructive commands are NEVER overridden."
        ) {
            OBRow(
                title: "Permission Preset",
                subtitle: state.actionPermissionState.preset.description
            ) {
                Picker("Preset", selection: Binding(
                    get: { state.actionPermissionState.preset },
                    set: { state.applyPermissionPreset($0) }
                )) {
                    ForEach(ActionPermissionPreset.allCases) { preset in
                        Text(preset.displayName).tag(preset)
                    }
                }
                .labelsHidden()
                .frame(width: 220)
            }

            OBRow(
                title: "Auto-Approve Proactive Cron Loops",
                subtitle: "Create and update scheduled loops without asking confirmation every time (or reply 'always' in Telegram once)"
            ) {
                Toggle("Auto-Approve Proactive Cron Loops", isOn: Binding(
                    get: { state.actionPermissionState.allowCronLoopCreation },
                    set: { val in
                        state.actionPermissionStore.updateState {
                            $0.preset = .custom
                            $0.allowCronLoopCreation = val
                        }
                        state.actionPermissionState = state.actionPermissionStore.currentState()
                    }
                ))
                .toggleStyle(.switch)
                .labelsHidden()
            }

            OBRow(
                title: "Auto-Approve Companion Config Tuning",
                subtitle: "Let the agent adjust scan intervals, channel/group inclusion, and nudge limits"
            ) {
                Toggle("Auto-Approve Companion Config Tuning", isOn: Binding(
                    get: { state.actionPermissionState.allowCompanionConfigChanges },
                    set: { val in
                        state.actionPermissionStore.updateState {
                            $0.preset = .custom
                            $0.allowCompanionConfigChanges = val
                        }
                        state.actionPermissionState = state.actionPermissionStore.currentState()
                    }
                ))
                .toggleStyle(.switch)
                .labelsHidden()
            }

            OBDivider()

            VStack(alignment: .leading, spacing: 10) {
                Text("Security-Approved Action Presets")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.secondary)

                ForEach(ActionPermissionStore.builtInPresetBundles) { bundle in
                    let isEnabled = state.actionPermissionState.enabledPresetBundleIDs.contains(bundle.id)
                    HStack(alignment: .top, spacing: 10) {
                        OBImage(name: bundle.iconName, size: 14)
                            .font(.system(size: 14, weight: .medium))
                            .foregroundStyle(isEnabled ? OBColor.positive : .secondary)
                            .frame(width: 20, alignment: .center)
                            .padding(.top, 2)

                        VStack(alignment: .leading, spacing: 3) {
                            Text(bundle.name)
                                .font(.system(size: 12.5, weight: .medium))
                            Text(bundle.description)
                                .font(.system(size: 11.5))
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }

                        Spacer(minLength: 8)

                        Toggle(bundle.name, isOn: Binding(
                            get: { state.actionPermissionState.enabledPresetBundleIDs.contains(bundle.id) },
                            set: { state.setPermissionPresetBundle(bundle.id, enabled: $0) }
                        ))
                        .toggleStyle(.switch)
                        .labelsHidden()
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)

            if !state.actionPermissionState.permanentRules.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Permanent 'Approve Always' Rules (\(state.actionPermissionState.permanentRules.count))")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.secondary)
                    ForEach(state.actionPermissionState.permanentRules) { rule in
                        HStack(spacing: 8) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(rule.label)
                                    .font(.system(size: 12.5, weight: .medium))
                                Text("\(rule.matchMode.rawValue): \(rule.pattern)")
                                    .font(.system(size: 11, design: .monospaced))
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            Button("Revoke", role: .destructive) {
                                state.revokePermanentApproval(id: rule.id)
                            }
                            .buttonStyle(.bordered).controlSize(.small)
                        }
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
            }
        }
    }

    private func riskColor(_ level: CommandRiskLevel) -> Color {
        switch level {
        case .safe: OBColor.positive
        case .low: OBColor.info
        case .medium: OBColor.warning
        case .high: Color(red: 0.90, green: 0.40, blue: 0.16)
        case .critical: OBColor.critical
        }
    }
}
