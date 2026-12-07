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
                        subtitle: "Основной канал агента",
                        detail: state.secondaryTGState.label,
                        icon: "paperplane.fill",
                        isReady: state.secondaryTGState.isConnected,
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
            Image(systemName: "sparkles")
                .font(.system(size: 28, weight: .medium))
                .foregroundStyle(.primary)
                .frame(width: 54, height: 54)
                .background(.quaternary.opacity(0.6), in: RoundedRectangle(cornerRadius: 14, style: .continuous))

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
