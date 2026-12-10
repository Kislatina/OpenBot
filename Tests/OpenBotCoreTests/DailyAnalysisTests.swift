import Foundation
import Testing
@testable import OpenBotCore

@Suite("Daily Analysis (Twice-Daily Capture Audit) Tests")
struct DailyAnalysisTests {

    private func makeDate(year: Int, month: Int, day: Int, hour: Int, minute: Int = 0, second: Int = 0) -> Date {
        var comps = DateComponents()
        comps.year = year
        comps.month = month
        comps.day = day
        comps.hour = hour
        comps.minute = minute
        comps.second = second
        return Calendar.current.date(from: comps)!
    }

    @Test("DailyAnalysisConfig defaults to enabled at recommended 09:00/21:00 and survives legacy AppConfig JSON")
    func defaultsAndLegacyDecode() throws {
        let config = DailyAnalysisConfig()
        #expect(config.enabled == true)
        #expect(config.morningHour == 9 && config.morningMinute == 0)
        #expect(config.eveningHour == 21 && config.eveningMinute == 0)
        #expect(config.loopsSeeded == false)
        #expect(config.timesSummary == "09:00 and 21:00")

        // Legacy config files have no `dailyAnalysis` key at all.
        let legacy = try JSONDecoder().decode(AppConfig.self, from: Data("{}".utf8))
        #expect(legacy.dailyAnalysis.enabled == true)
        #expect(legacy.dailyAnalysis.timesSummary == "09:00 and 21:00")

        // Out-of-range values clamp instead of failing decode.
        let clamped = DailyAnalysisConfig(enabled: true, morningHour: 99, morningMinute: -5, eveningHour: -1, eveningMinute: 120)
        #expect(clamped.morningHour == 23 && clamped.morningMinute == 0)
        #expect(clamped.eveningHour == 0 && clamped.eveningMinute == 59)
    }

    @Test("Equal morning/evening times shift the evening sweep one hour later (with midnight wrap)")
    func equalTimesShiftEvening() {
        let same = DailyAnalysisConfig(morningHour: 21, morningMinute: 0, eveningHour: 21, eveningMinute: 0)
        #expect(same.resolvedMorningTime.hour == 21 && same.resolvedMorningTime.minute == 0)
        #expect(same.resolvedEveningTime.hour == 22 && same.resolvedEveningTime.minute == 0)

        let wrap = DailyAnalysisConfig(morningHour: 23, morningMinute: 30, eveningHour: 23, eveningMinute: 30)
        #expect(wrap.resolvedEveningTime.hour == 0 && wrap.resolvedEveningTime.minute == 30)

        let distinct = DailyAnalysisConfig(morningHour: 8, morningMinute: 15, eveningHour: 22, eveningMinute: 45)
        #expect(distinct.resolvedEveningTime.hour == 22 && distinct.resolvedEveningTime.minute == 45)
        #expect(distinct.timesSummary == "08:15 and 22:45")
    }

    @Test("Factory builds two agent-turn daily requests with markers, audit instructions, and silent reporting")
    func factoryRequests() {
        let config = DailyAnalysisConfig(morningHour: 8, morningMinute: 30, eveningHour: 21, eveningMinute: 15)
        let made = DailyAnalysisLoopFactory.makeRequests(config: config)
        #expect(made.count == 2)
        #expect(made[0].kind == .morning)
        #expect(made[1].kind == .evening)

        #expect(made[0].request.name == "Daily Analysis — Morning")
        #expect(made[1].request.name == "Daily Analysis — Evening")
        #expect(made[0].request.schedule == .daily(hour: 8, minute: 30, weekdays: nil))
        #expect(made[1].request.schedule == .daily(hour: 21, minute: 15, weekdays: nil))
        for entry in made {
            #expect(entry.request.actionMode == .agentTurn)
            #expect(entry.request.respectQuietHours == false)
            #expect(entry.request.allowCallEscalation == false)
            #expect(entry.request.prompt.contains(entry.kind.promptMarker))
            #expect(entry.request.prompt.contains("SESSION_RECENT"))
            #expect(entry.request.prompt.contains("TASK_LEDGER"))
            #expect(entry.request.prompt.contains("MEMORY_SAVE"))
            #expect(entry.request.prompt.contains("USER_PROFILE_UPDATE"))
            #expect(entry.request.prompt.contains("PRIMARY_TG"))
            #expect(entry.request.prompt.contains("CONNECTOR_QUERY"))
            #expect(entry.request.prompt.contains("FOLLOW THROUGH"))
            #expect(entry.request.prompt.contains("[[NO_ACTION]][[/NO_ACTION]]"))
            #expect(entry.request.prompt.contains("Never use [[CALL_OWNER]]"))
        }

        #expect(DailyAnalysisLoopFactory.expectedSchedule(for: .morning, config: config) == .daily(hour: 8, minute: 30, weekdays: nil))

        // Marker-based recognition distinguishes system loops from user loops.
        let systemLoop = ProactiveLoop(name: "x", prompt: "do things\n" + DailyAnalysisLoopFactory.SweepKind.evening.promptMarker, schedule: .daily(hour: 21, minute: 0, weekdays: nil), ownerChatID: "42")
        #expect(DailyAnalysisLoopFactory.systemKind(of: systemLoop) == .evening)
        #expect(DailyAnalysisLoopFactory.isDailyAnalysisLoop(systemLoop) == true)
        let userLoop = ProactiveLoop(name: "Mine", prompt: "custom prompt", schedule: .daily(hour: 21, minute: 0, weekdays: nil), ownerChatID: "42")
        #expect(DailyAnalysisLoopFactory.systemKind(of: userLoop) == nil)
        #expect(DailyAnalysisLoopFactory.isDailyAnalysisLoop(userLoop) == false)
    }

    @Test("Built-in system-daily-capture-audit skill documents sources, recording, follow-through, and silent reporting")
    func systemSkillDocumentsAudit() throws {
        let skill = try #require(SystemSkillsCatalog.skill(withID: "system-daily-capture-audit"))
        #expect(skill.isEnabled)
        #expect(skill.instructions.contains("SESSION_RECENT"))
        #expect(skill.instructions.contains("task_ledger"))
        #expect(skill.instructions.contains("user_profile_update"))
        #expect(skill.instructions.contains("Follow through"))
        #expect(skill.instructions.contains("[[NO_ACTION]][[/NO_ACTION]]"))
        #expect(skill.instructions.contains("catch-up"))
        #expect(!skill.instructions.lowercased().contains("nova poshta"))
        #expect(!skill.instructions.lowercased().contains("timur"))
    }

    @Test("Seeded Daily Analysis loops claim once at their configured times via the scheduler")
    func schedulerIntegration() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("openbot-daily-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let scheduler = ProactiveLoopScheduler(storageURL: dir.appendingPathComponent("proactive_loops.json"))

        let config = DailyAnalysisConfig(morningHour: 9, morningMinute: 0, eveningHour: 21, eveningMinute: 0)
        let seededAt = makeDate(year: 2026, month: 1, day: 5, hour: 7, minute: 0)
        var created: [ProactiveLoop] = []
        for entry in DailyAnalysisLoopFactory.makeRequests(config: config) {
            created.append(try scheduler.createLoop(from: entry.request, ownerChatID: "42", now: seededAt))
        }
        #expect(created.count == 2)
        #expect(created[0].nextRunAt == makeDate(year: 2026, month: 1, day: 5, hour: 9))
        #expect(created[1].nextRunAt == makeDate(year: 2026, month: 1, day: 5, hour: 21))

        // 09:00:30 — only the morning sweep is due.
        let claimTime = makeDate(year: 2026, month: 1, day: 5, hour: 9, minute: 0, second: 30)
        let due = scheduler.claimDueLoops(now: claimTime, quietHours: QuietHoursConfig(), verifiedOwnerID: 42)
        #expect(due.count == 1)
        #expect(due.first?.id == created[0].id)

        // After completion the morning sweep reschedules to tomorrow 09:00 (daily semantics),
        // while an overdue evening sweep still claims exactly once (catch-up after sleep/off —
        // the sweep window then expands from lastRunAt).
        scheduler.completeRun(id: created[0].id, succeeded: true, status: "Completed agent turn", finishedAt: claimTime.addingTimeInterval(120))
        let morningAfter = scheduler.loop(withID: created[0].id)
        #expect(morningAfter?.lastRunAt != nil)
        #expect(morningAfter?.nextRunAt == makeDate(year: 2026, month: 1, day: 6, hour: 9))

        let eveningClaim = scheduler.claimDueLoops(
            now: makeDate(year: 2026, month: 1, day: 6, hour: 10),
            quietHours: QuietHoursConfig(),
            verifiedOwnerID: 42
        )
        // Evening sweep overdue since Jan 5 21:00 claims once; morning sweep is due Jan 6 09:00 too.
        #expect(eveningClaim.contains { $0.id == created[1].id })
    }
}
