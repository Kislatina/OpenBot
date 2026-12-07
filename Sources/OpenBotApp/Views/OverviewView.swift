import AppKit
import OpenBotCore
import SwiftUI

struct OverviewView: View {
    @Environment(AppState.self) private var state

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                headerCard

                LazyVGrid(columns: [GridItem(.adaptive(minimum: 260), spacing: 16)], spacing: 16) {
                    statusCard(
                        title: "AI Мозг",
                        subtitle: state.config.ai.provider.displayName,
                        detail: state.config.ai.primaryModel,
                        icon: "cpu",
                        isReady: state.hasAIKey || state.config.ai.provider == .ollama,
                        actionSection: .aiAndCalls
                    )

                    statusCard(
                        title: "Realtime Звонки",
                        subtitle: state.config.realtimeVoice.provider.displayName,
                        detail: state.realtimeValidation.isReady ? "Голос: \(state.config.realtimeVoice.voice)" : "Требуется настройка",
                        icon: "phone.badge.waveform",
                        isReady: state.realtimeValidation.isReady,
                        actionSection: .aiAndCalls
                    )

                    statusCard(
                        title: "Вторичный Telegram",
                        subtitle: state.telegramAgentState.isRunning ? "Агент в сети (Online)" : "Основной канал агента",
                        detail: state.secondaryTGState.isConnected ? state.telegramAgentState.label : state.secondaryTGState.label,
                        icon: "paperplane.fill",
                        isReady: state.secondaryTGState.isConnected && state.telegramAgentState.isRunning,
                        actionSection: .telegram
                    )

                    statusCard(
                        title: "Основной Telegram",
                        subtitle: "Плагин контекста (read-only)",
                        detail: state.config.primaryTelegramPlugin.enabled ? state.primaryTGState.label : "Плагин выключен",
                        icon: "person.crop.circle",
                        isReady: state.config.primaryTelegramPlugin.enabled && state.primaryTGState.isConnected,
                        actionSection: .telegram
                    )

                    statusCard(
                        title: "Память (Obsidian)",
                        subtitle: "Граф долгосрочной памяти",
                        detail: "\(state.memoryGraph.notes.count) заметок · \(state.memoryGraph.edges.count) связей",
                        icon: "brain.head.profile",
                        isReady: !state.memoryGraph.notes.isEmpty,
                        actionSection: .memory
                    )

                    statusCard(
                        title: "Скиллы и команды",
                        subtitle: "Модульные инструкции SKILL.md",
                        detail: state.skills.isEmpty ? "Каталог готов · /help в чате" : "\(state.skills.filter(\.isEnabled).count) активных из \(state.skills.count)",
                        icon: "wand.and.stars",
                        isReady: state.config.skillsPlugin.enabled && !state.skills.filter(\.isEnabled).isEmpty,
                        actionSection: .skills
                    )

                    statusCard(
                        title: "Decision-модель",
                        subtitle: state.config.decisionModel.provider.displayName,
                        detail: state.config.decisionModel.enabled ? state.config.decisionModel.model : "Выключена (single forward pass)",
                        icon: "dial.high",
                        isReady: state.config.decisionModel.enabled && (state.hasDecisionKey || state.config.decisionModel.provider == .customDecisionAPI),
                        actionSection: .aiAndCalls
                    )

                    statusCard(
                        title: "Локальные голосовые",
                        subtitle: "Parakeet v3 / MLX офлайн",
                        detail: state.sttEnvironment.isReadyToTranscribe ? "Готов: \(state.config.localVoiceSTTPlugin.activeModelID)" : "Требуется установка окружения",
                        icon: "waveform.badge.mic",
                        isReady: state.sttEnvironment.isReadyToTranscribe,
                        actionSection: .localVoice
                    )

                    statusCard(
                        title: "Linux VM агента",
                        subtitle: "Apple Virtualization.framework",
                        detail: state.vmState.label,
                        icon: "desktopcomputer.and.macbook",
                        isReady: state.vmState.isRunning || state.vmReadiness.readyToBoot,
                        actionSection: .agentVM
                    )

                    statusCard(
                        title: "Безопасность терминала",
                        subtitle: "Встроенный модуль ядра",
                        detail: state.config.security.commandRiskCheckEnabled ? "Оценка рисков активна" : "Проверка отключена",
                        icon: "shield.lefthalf.filled",
                        isReady: state.config.security.commandRiskCheckEnabled,
                        actionSection: .security
                    )
                }

                futureServerNotice
            }
            .padding(28)
        }
    }

    private var headerCard: some View {
        HStack(alignment: .center, spacing: 18) {
            appLogoView
                .frame(width: 56, height: 56)
                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                .shadow(color: .black.opacity(0.18), radius: 6, y: 2)

            VStack(alignment: .leading, spacing: 4) {
                Text("OpenBot")
                    .font(.title2.weight(.semibold))
                Text("Локальный проактивный агент на macOS. Настройте подключения ниже — секреты хранятся только в системном Keychain.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }

            Spacer()

            GlassEffectContainer(spacing: 10) {
                HStack(spacing: 10) {
                    Button("Проверить AI") {
                        Task { await state.verifyAIConnection() }
                    }
                    .buttonStyle(.glass)

                    Button("Настроить Telegram") {
                        state.selectedSection = .telegram
                    }
                    .buttonStyle(.glassProminent)
                }
            }
        }
        .padding(20)
        .background(.background.secondary, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    @ViewBuilder
    private var appLogoView: some View {
        if let url = Bundle.module.url(forResource: "OpenBotIcon", withExtension: "png"),
           let nsImage = NSImage(contentsOf: url) {
            Image(nsImage: nsImage)
                .resizable()
                .interpolation(.high)
                .aspectRatio(contentMode: .fill)
        } else {
            Image(systemName: "sparkles")
                .font(.system(size: 28, weight: .medium))
                .foregroundStyle(.primary)
                .frame(width: 56, height: 56)
                .background(.quaternary.opacity(0.6), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
    }

    private func statusCard(
        title: String,
        subtitle: String,
        detail: String,
        icon: String,
        isReady: Bool,
        actionSection: SidebarSection
    ) -> some View {
        Button {
            state.selectedSection = actionSection
        } label: {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Image(systemName: icon)
                        .font(.title3)
                        .foregroundStyle(.primary)
                    Spacer()
                    Circle()
                        .fill(isReady ? Color.green : Color.orange.opacity(0.8))
                        .frame(width: 8, height: 8)
                }

                VStack(alignment: .leading, spacing: 3) {
                    Text(title)
                        .font(.headline)
                        .foregroundStyle(.primary)
                    Text(subtitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Text(detail)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(16)
            .background(.background.secondary, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .buttonStyle(.plain)
    }

    private var futureServerNotice: some View {
        HStack(spacing: 12) {
            Image(systemName: "cloud")
                .font(.title3)
                .foregroundStyle(.secondary)
            VStack(alignment: .leading, spacing: 2) {
                Text("Серверный компаньон 24/7 — в дорожной карте")
                    .font(.subheadline.weight(.medium))
                Text("Конфигурация AI, Realtime-звонков, вторичного Telegram и Obsidian Vault сразу проектируются с поддержкой синхронизации на сервер. Подробности — в OPENBOT_PLAN.nn.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.background.secondary.opacity(0.6), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }
}
