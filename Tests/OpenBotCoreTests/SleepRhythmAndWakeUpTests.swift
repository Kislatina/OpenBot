import Foundation
import Testing
@testable import OpenBotCore

@Suite("Sleep Rhythm, Adaptive Quiet Hours & Wake-Up Plans")
struct SleepRhythmAndWakeUpTests {

    private var utcCalendar: Calendar {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(secondsFromGMT: 0)!
        return cal
    }

    private func date(_ year: Int, _ month: Int, _ day: Int, _ hour: Int, _ minute: Int) -> Date {
        var comps = DateComponents()
        comps.year = year
        comps.month = month
        comps.day = day
        comps.hour = hour
        comps.minute = minute
        comps.second = 0
        comps.timeZone = TimeZone(secondsFromGMT: 0)
        return utcCalendar.date(from: comps)!
    }

    @Test("Bridges multiple nocturnal insomnia Telegram checks without skewing bedtime or wake-up")
    func bridgesInsomniaChecks() throws {
        // Evening active: 20:00–23:30 -> sleep-day min 240..450
        // Insomnia blip #1: 02:30–02:42 -> 630..642 (12m)
        // Insomnia blip #2: 04:20–04:28 -> 740..748 (8m)
        // Morning active: 07:30–09:00 -> 930..1020
        let intervals = [
            SleepActivityInterval(start: 240, end: 450),
            SleepActivityInterval(start: 630, end: 642),
            SleepActivityInterval(start: 740, end: 748),
            SleepActivityInterval(start: 930, end: 1020)
        ]

        let record = try #require(
            SleepRhythmAnalyzer.extractSleepRecord(sleepDayKey: "2026-12-10", intervals: intervals)
        )
        #expect(record.sleepMinute == 450) // 23:30
        #expect(record.wakeMinute == 930)  // 07:30
        #expect(record.nocturnalWakeCount == 2)
    }

    @Test("Does not misclassify morning wake-up + shower/commute as insomnia")
    func preservesMorningWakeBeforeCommute() throws {
        // Evening: 20:00–23:30 (240..450)
        // Morning wake + phone check: 07:30–07:40 (930..940)
        // Shower + commute offline 80m, then online at 09:00–12:00 (1020..1200)
        let intervals = [
            SleepActivityInterval(start: 240, end: 450),
            SleepActivityInterval(start: 930, end: 940),
            SleepActivityInterval(start: 1020, end: 1200)
        ]

        let record = try #require(
            SleepRhythmAnalyzer.extractSleepRecord(sleepDayKey: "2026-12-10", intervals: intervals)
        )
        #expect(record.sleepMinute == 450) // 23:30
        #expect(record.wakeMinute == 930)  // 07:30 (not pushed to 09:00)
        #expect(record.nocturnalWakeCount == 0)
    }

    @Test("Computes midnight-crossing median accurately and responds to configurable lookback window")
    func midnightCrossingMedianAndWindowSwitch() throws {
        // Days 1..7 (older): early schedule 22:30 (390) -> 06:30 (870)
        // Days 8..14 (recent): late schedule crossing midnight 00:30 (510), 01:00 (540), 23:30 (450) -> 08:30 (990)
        var records: [DailySleepRecord] = []
        for day in 1...7 {
            records.append(DailySleepRecord(
                sleepDayKey: String(format: "2026-12-%02d", day),
                sleepMinute: 390, // 22:30
                wakeMinute: 870   // 06:30
            ))
        }
        let recentSleeps = [450, 510, 540, 510, 480, 540, 510] // median = 510 (00:30)
        for (idx, sleepMin) in recentSleeps.enumerated() {
            records.append(DailySleepRecord(
                sleepDayKey: String(format: "2026-12-%02d", 8 + idx),
                sleepMinute: sleepMin,
                wakeMinute: 990 // 08:30
            ))
        }

        let ref = date(2026, 12, 14, 18, 0) // sleep-day 2026-12-14

        // Last 7 days -> should reflect late midnight-crossing schedule (~00:30 -> 08:30 -> 01:00..09:00)
        let summary7 = SleepRhythmAnalyzer.summarize(records: records, windowDays: 7, referenceDate: ref, calendar: utcCalendar)
        #expect(summary7.isReady)
        #expect(summary7.medianSleepMinuteOfDay == 30)  // 00:30 (NOT noon!)
        #expect(summary7.medianWakeMinuteOfDay == 510)  // 08:30
        #expect(summary7.recommendedStartHour == 1)
        #expect(summary7.recommendedEndHour == 9)

        // Last 14 days -> blends both halves (median sleep ~23:00, wake ~07:30)
        let summary14 = SleepRhythmAnalyzer.summarize(records: records, windowDays: 14, referenceDate: ref, calendar: utcCalendar)
        #expect(summary14.isReady)
        #expect(summary14.sleepSampleCount == 14)
        #expect(summary14.recommendedStartHour == 23)
        #expect(summary14.recommendedEndHour == 8)
    }

    @Test("ProactiveCompanionEngine adapts quiet hours after 3+ nights of Telegram presence including insomnia blips")
    func engineEndToEndAdaptiveQuietHours() throws {
        let tmp = FileManager.default.temporaryDirectory
            .appendingPathComponent("sleep-rhythm-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: tmp) }

        let engine = ProactiveCompanionEngine(storageURL: tmp)

        // Simulate 4 nights: sleep at 23:45, brief insomnia check at 03:10..03:20, wake at 07:40
        for day in 10...13 {
            engine.recordTelegramPresence(isOnline: true, now: date(2026, 12, day, 22, 0), calendar: utcCalendar)
            engine.recordTelegramPresence(isOnline: false, lastSeen: date(2026, 12, day, 23, 45), now: date(2026, 12, day, 23, 46), calendar: utcCalendar)
            // Nocturnal insomnia blip
            engine.recordTelegramPresence(isOnline: true, now: date(2026, 12, day + 1, 3, 10), calendar: utcCalendar)
            engine.recordTelegramPresence(isOnline: false, lastSeen: date(2026, 12, day + 1, 3, 20), now: date(2026, 12, day + 1, 3, 21), calendar: utcCalendar)
            // Real morning wake-up
            engine.recordTelegramPresence(isOnline: true, now: date(2026, 12, day + 1, 7, 40), calendar: utcCalendar)
            engine.recordTelegramPresence(isOnline: true, now: date(2026, 12, day + 1, 9, 0), calendar: utcCalendar)
        }

        let manual = QuietHoursConfig(enabled: true, startHour: 22, endHour: 6, autoAdapt: true, adaptationWindowDays: 14)
        let adapted = engine.adaptedQuietHours(from: manual, now: date(2026, 12, 14, 10, 0), calendar: utcCalendar)
        // 23:45 rounds to 00:00; 07:40 rounds to 08:00
        #expect(adapted.startHour == 0)
        #expect(adapted.endHour == 8)

        // When autoAdapt is disabled, manual hours remain untouched
        let disabled = QuietHoursConfig(enabled: true, startHour: 22, endHour: 6, autoAdapt: false, adaptationWindowDays: 14)
        #expect(engine.adaptedQuietHours(from: disabled, now: date(2026, 12, 14, 10, 0), calendar: utcCalendar) == disabled)
    }

    @Test("One-shot on_wake_up plan waits for next morning, ignores evening & insomnia checks, and runs once")
    func oneShotWakeUpPlanLifecycle() throws {
        let tmp = FileManager.default.temporaryDirectory
            .appendingPathComponent("wakeup-loop-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: tmp) }

        let scheduler = ProactiveLoopScheduler(storageURL: tmp)

        // User asks at 23:00: "when I wake up tomorrow, send me the report"
        let createdAt = date(2026, 12, 14, 23, 0)
        let payload = """
        {"name": "Morning Report", "prompt": "Send the report", "schedule_type": "on_wake_up", "after_hour": 6}
        """
        let req = try ProactiveLoopCreateRequest.parse(from: payload, now: createdAt, calendar: utcCalendar).get()
        #expect(req.maxRuns == 1)
        #expect(req.respectQuietHours == false)
        #expect(req.notBefore == date(2026, 12, 15, 6, 0))

        let loop = try scheduler.createLoop(from: req, ownerChatID: "42", now: createdAt, calendar: utcCalendar)
        let quiet = QuietHoursConfig(enabled: true, startHour: 23, endHour: 8)

        // 23:05 same evening while still online -> MUST NOT fire
        let sameEvening = scheduler.claimFirstOnlineLoops(now: date(2026, 12, 14, 23, 5), quietHours: quiet, verifiedOwnerID: 42, calendar: utcCalendar)
        #expect(sameEvening.isEmpty)

        // 02:40 insomnia check -> MUST NOT fire
        let insomniaCheck = scheduler.claimFirstOnlineLoops(now: date(2026, 12, 15, 2, 40), quietHours: quiet, verifiedOwnerID: 42, calendar: utcCalendar)
        #expect(insomniaCheck.isEmpty)

        // 07:15 real wake-up (even though quiet hours end at 08:00) -> MUST fire!
        let morningWake = scheduler.claimFirstOnlineLoops(now: date(2026, 12, 15, 7, 15), quietHours: quiet, verifiedOwnerID: 42, calendar: utcCalendar)
        #expect(morningWake.count == 1)
        #expect(morningWake.first?.id == loop.id)

        // Mark finished -> runCount reaches maxRuns (1), must not fire again next day
        scheduler.completeRun(id: loop.id, succeeded: true, status: "Delivered", finishedAt: date(2026, 12, 15, 7, 16), calendar: utcCalendar)
        let nextDay = scheduler.claimFirstOnlineLoops(now: date(2026, 12, 16, 8, 0), quietHours: quiet, verifiedOwnerID: 42, calendar: utcCalendar)
        #expect(nextDay.isEmpty)
    }

    @Test("QuietHoursConfig decodes legacy JSON without autoAdapt or adaptationWindowDays")
    func legacyQuietHoursConfigDecode() throws {
        let legacyJSON = #"{"enabled":true,"startHour":23,"endHour":7,"allowCriticalCalls":false}"#
        let decoded = try JSONDecoder().decode(QuietHoursConfig.self, from: Data(legacyJSON.utf8))
        #expect(decoded.enabled == true)
        #expect(decoded.startHour == 23)
        #expect(decoded.endHour == 7)
        #expect(decoded.autoAdapt == false)
        #expect(decoded.adaptationWindowDays == 14)
    }
}
