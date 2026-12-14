import Foundation

// MARK: - Sleep & Wake Rhythm Models

/// A merged active presence interval inside a single sleep-day (`0..<1440`, where `0 = 16:00` local time).
public struct SleepActivityInterval: Codable, Equatable, Sendable {
    public var start: Int
    public var end: Int

    public init(start: Int, end: Int) {
        let clampedStart = min(max(start, 0), 1439)
        let clampedEnd = min(max(end, clampedStart), 1439)
        self.start = clampedStart
        self.end = clampedEnd
    }

    public var durationMinutes: Int {
        max(0, end - start)
    }
}

/// Learned sleep and wake boundaries for one sleep-day (anchored at 16:00 local time so midnight crossings stay linear).
public struct DailySleepRecord: Codable, Equatable, Sendable {
    /// Local date (`yyyy-MM-dd`) of the 16:00 anchor that starts this sleep-day.
    public var sleepDayKey: String
    /// Bedtime expressed in sleep-day minutes (`0 = 16:00`, `480 = 00:00`, `900 = 07:00`).
    public var sleepMinute: Int?
    /// Wake-up time expressed in sleep-day minutes (`0 = 16:00`, `480 = 00:00`, `900 = 07:00`).
    public var wakeMinute: Int?
    /// Number of brief nocturnal micro-awakenings (insomnia checks) bridged inside the main sleep block.
    public var nocturnalWakeCount: Int

    public init(
        sleepDayKey: String,
        sleepMinute: Int? = nil,
        wakeMinute: Int? = nil,
        nocturnalWakeCount: Int = 0
    ) {
        self.sleepDayKey = sleepDayKey
        self.sleepMinute = sleepMinute
        self.wakeMinute = wakeMinute
        self.nocturnalWakeCount = max(0, nocturnalWakeCount)
    }
}

/// Aggregated sleep/wake rhythm over a configurable lookback window.
public struct SleepRhythmSummary: Equatable, Sendable {
    public let windowDays: Int
    public let sleepSampleCount: Int
    public let wakeSampleCount: Int
    public let medianSleepMinuteOfDay: Int?
    public let medianWakeMinuteOfDay: Int?
    public let recommendedStartHour: Int?
    public let recommendedEndHour: Int?
    public let minimumRequiredSamples: Int

    public init(
        windowDays: Int,
        sleepSampleCount: Int,
        wakeSampleCount: Int,
        medianSleepMinuteOfDay: Int?,
        medianWakeMinuteOfDay: Int?,
        recommendedStartHour: Int?,
        recommendedEndHour: Int?,
        minimumRequiredSamples: Int = SleepRhythmAnalyzer.minimumSamplesForAdaptation
    ) {
        self.windowDays = windowDays
        self.sleepSampleCount = sleepSampleCount
        self.wakeSampleCount = wakeSampleCount
        self.medianSleepMinuteOfDay = medianSleepMinuteOfDay
        self.medianWakeMinuteOfDay = medianWakeMinuteOfDay
        self.recommendedStartHour = recommendedStartHour
        self.recommendedEndHour = recommendedEndHour
        self.minimumRequiredSamples = minimumRequiredSamples
    }

    public var isReady: Bool {
        recommendedStartHour != nil && recommendedEndHour != nil
    }

    public var formattedSleepTime: String? {
        medianSleepMinuteOfDay.map(SleepRhythmAnalyzer.formatWallClockMinute)
    }

    public var formattedWakeTime: String? {
        medianWakeMinuteOfDay.map(SleepRhythmAnalyzer.formatWallClockMinute)
    }
}

// MARK: - Insomnia-Resilient Sleep/Wake Analyzer

/// Pure, deterministic sleep/wake rhythm analyzer.
///
/// Uses a shifted 16:00-anchored "sleep-day" clock so bedtimes before and after midnight (e.g. 23:30 and 01:15)
/// remain continuous on a single `0..<1440` timeline, bridges brief nocturnal awakenings (insomnia Telegram checks),
/// and summarizes rolling N-day windows with medians to resist one-off outliers.
public enum SleepRhythmAnalyzer {
    /// Anchor hour for a sleep-day (`16:00` local time), matching `QuietHoursLandscape`.
    public static let anchorHour = 16
    public static let anchorMinutes = anchorHour * 60
    /// Maximum history retained in state so users can freely switch lookback windows up to 90 days.
    public static let maxRetainedDays = 90
    /// Minimum days of both bedtime and wake samples required before auto-adapting quiet hours.
    public static let minimumSamplesForAdaptation = 3

    /// Adjacent active pings within this gap are coalesced into one continuous active interval.
    public static let mergeGapMinutes = 12
    /// Minimum total offline gap (3.5 hours) to qualify as a primary sleep period.
    public static let minimumSleepGapMinutes = 210
    /// Maximum duration of a nocturnal micro-awakening (insomnia check) eligible for bridging.
    public static let maxInsomniaBlipMinutes = 45
    /// Minimum offline gap required before a nocturnal blip to treat it as mid-sleep.
    public static let minGapBeforeBlipMinutes = 45
    /// Minimum offline gap required after a blip before 06:00 (`840` sleep-day min).
    public static let minGapAfterNightBlipMinutes = 45
    /// Minimum offline gap required after a blip at/after 06:00 so morning shower/commute is not misclassified as insomnia.
    public static let minGapAfterMorningBlipMinutes = 90

    /// Returns the `yyyy-MM-dd` key of the sleep-day containing `date` (days roll over at 16:00 local time).
    public static func sleepDayKey(for date: Date, calendar: Calendar = .current) -> String {
        let comps = calendar.dateComponents([.year, .month, .day, .hour], from: date)
        let hour = comps.hour ?? 0
        let anchorDate: Date
        if hour < anchorHour {
            anchorDate = calendar.date(byAdding: .day, value: -1, to: date) ?? date
        } else {
            anchorDate = date
        }
        let anchorComps = calendar.dateComponents([.year, .month, .day], from: anchorDate)
        return String(format: "%04d-%02d-%02d", anchorComps.year ?? 0, anchorComps.month ?? 0, anchorComps.day ?? 0)
    }

    /// Converts a wall-clock date into sleep-day minutes (`0 = 16:00`, `480 = 00:00`, `900 = 07:00`, `1439 = 15:59`).
    public static func sleepDayMinute(for date: Date, calendar: Calendar = .current) -> Int {
        let comps = calendar.dateComponents([.hour, .minute], from: date)
        let wallMinute = (comps.hour ?? 0) * 60 + (comps.minute ?? 0)
        return sleepDayMinute(fromWallClockMinute: wallMinute)
    }

    public static func sleepDayMinute(fromWallClockMinute wallMinute: Int) -> Int {
        ((wallMinute - anchorMinutes) % 1440 + 1440) % 1440
    }

    public static func wallClockMinute(fromSleepDayMinute sleepDayMin: Int) -> Int {
        ((sleepDayMin + anchorMinutes) % 1440 + 1440) % 1440
    }

    public static func formatWallClockMinute(_ wallMinute: Int) -> String {
        let normalized = ((wallMinute % 1440) + 1440) % 1440
        return String(format: "%02d:%02d", normalized / 60, normalized % 60)
    }

    /// Inserts an active interval `[start, end]` and merges intervals separated by `<= mergeGapMinutes`.
    public static func mergeInterval(
        _ incoming: SleepActivityInterval,
        into existing: [SleepActivityInterval]
    ) -> [SleepActivityInterval] {
        var sorted = existing
        sorted.append(incoming)
        sorted.sort { lhs, rhs in
            if lhs.start != rhs.start { return lhs.start < rhs.start }
            return lhs.end < rhs.end
        }
        var merged: [SleepActivityInterval] = []
        for item in sorted {
            if let last = merged.last, item.start <= last.end + mergeGapMinutes {
                merged[merged.count - 1] = SleepActivityInterval(start: last.start, end: max(last.end, item.end))
            } else {
                merged.append(item)
            }
        }
        return merged
    }

    /// Extracts sleep and wake boundaries from a sleep-day's active intervals, bridging brief nocturnal awakenings.
    public static func extractSleepRecord(
        sleepDayKey: String,
        intervals rawIntervals: [SleepActivityInterval]
    ) -> DailySleepRecord? {
        guard !rawIntervals.isEmpty else { return nil }

        // Ensure intervals are sorted and merged.
        var working: [SleepActivityInterval] = []
        for interval in rawIntervals.sorted(by: { $0.start < $1.start }) {
            working = mergeInterval(interval, into: working)
        }

        // Iteratively bridge brief nocturnal micro-awakenings (insomnia checks) surrounded by sleep gaps.
        var bridgedCount = 0
        var didBridge = true
        while didBridge && working.count >= 3 {
            didBridge = false
            for idx in 1..<(working.count - 1) {
                let candidate = working[idx]
                let gapBefore = candidate.start - working[idx - 1].end
                let gapAfter = working[idx + 1].start - candidate.end
                let minAfter = candidate.start < 840 ? minGapAfterNightBlipMinutes : minGapAfterMorningBlipMinutes
                // Only bridge brief awakenings inside plausible mid-sleep hours (23:00..10:00 = 420..<1080)
                // after at least 45m of prior offline time (90m before midnight so late-evening sessions aren't bridged).
                let minBefore = candidate.start < 480 ? 90 : minGapBeforeBlipMinutes
                if candidate.start >= 420,
                   candidate.start < 1080,
                   candidate.durationMinutes <= maxInsomniaBlipMinutes,
                   gapBefore >= minBefore,
                   gapAfter >= minAfter {
                    working.remove(at: idx)
                    bridgedCount += 1
                    didBridge = true
                    break
                }
            }
        }

        // Locate the longest plausible primary sleep gap between adjacent substantial active intervals.
        var bestGap = 0
        var bestSleepMin: Int?
        var bestWakeMin: Int?

        if working.count >= 2 {
            for idx in 0..<(working.count - 1) {
                let sleepMin = working[idx].end
                let wakeMin = working[idx + 1].start
                let gap = wakeMin - sleepMin
                // Plausible bedtime: 18:00 (120) .. 06:30 (870). Plausible wake: 03:00 (660) .. 15:00 (1380).
                guard gap >= minimumSleepGapMinutes,
                      (120...870).contains(sleepMin),
                      (660...1380).contains(wakeMin) else {
                    continue
                }
                if gap > bestGap {
                    bestGap = gap
                    bestSleepMin = sleepMin
                    bestWakeMin = wakeMin
                }
            }
        }

        if let bestSleepMin, let bestWakeMin {
            return DailySleepRecord(
                sleepDayKey: sleepDayKey,
                sleepMinute: bestSleepMin,
                wakeMinute: bestWakeMin,
                nocturnalWakeCount: bridgedCount
            )
        }

        // Graceful fallback when no evening activity was captured (e.g. app launched in the morning):
        // record the first morning active interval in 05:00..14:00 (`780...1320`).
        if let firstMorning = working.first(where: { (780...1320).contains($0.start) }) {
            return DailySleepRecord(
                sleepDayKey: sleepDayKey,
                sleepMinute: nil,
                wakeMinute: firstMorning.start,
                nocturnalWakeCount: bridgedCount
            )
        }

        return nil
    }

    /// Computes median bedtime, median wake time, and recommended quiet hours over the last `windowDays`.
    public static func summarize(
        records: [DailySleepRecord],
        windowDays: Int,
        referenceDate: Date = Date(),
        calendar: Calendar = .current
    ) -> SleepRhythmSummary {
        let clampedWindow = min(
            max(windowDays, QuietHoursConfig.minAdaptationWindowDays),
            QuietHoursConfig.maxAdaptationWindowDays
        )
        let cutoffKey = cutoffSleepDayKey(windowDays: clampedWindow, referenceDate: referenceDate, calendar: calendar)
        let recent = records.filter { $0.sleepDayKey >= cutoffKey }

        let sleepSamples = recent.compactMap(\.sleepMinute).sorted()
        let wakeSamples = recent.compactMap(\.wakeMinute).sorted()

        let medianSleepDayMin = median(of: sleepSamples)
        let medianWakeDayMin = median(of: wakeSamples)

        let medianSleepWall = medianSleepDayMin.map(wallClockMinute(fromSleepDayMinute:))
        let medianWakeWall = medianWakeDayMin.map(wallClockMinute(fromSleepDayMinute:))

        var recStart: Int?
        var recEnd: Int?

        if sleepSamples.count >= minimumSamplesForAdaptation,
           wakeSamples.count >= minimumSamplesForAdaptation,
           let sleepMin = medianSleepDayMin,
           let wakeMin = medianWakeDayMin,
           let sleepWall = medianSleepWall,
           let wakeWall = medianWakeWall {
            let sleepDuration = wakeMin - sleepMin
            if sleepDuration >= 240 && sleepDuration <= 840 {
                let startH = ((sleepWall + 30) / 60) % 24
                let endH = ((wakeWall + 30) / 60) % 24
                if startH != endH {
                    recStart = startH
                    recEnd = endH
                }
            }
        }

        return SleepRhythmSummary(
            windowDays: clampedWindow,
            sleepSampleCount: sleepSamples.count,
            wakeSampleCount: wakeSamples.count,
            medianSleepMinuteOfDay: medianSleepWall,
            medianWakeMinuteOfDay: medianWakeWall,
            recommendedStartHour: recStart,
            recommendedEndHour: recEnd,
            minimumRequiredSamples: minimumSamplesForAdaptation
        )
    }

    private static func median(of sorted: [Int]) -> Int? {
        guard !sorted.isEmpty else { return nil }
        let mid = sorted.count / 2
        if sorted.count % 2 == 1 {
            return sorted[mid]
        } else {
            return (sorted[mid - 1] + sorted[mid]) / 2
        }
    }

    private static func cutoffSleepDayKey(windowDays: Int, referenceDate: Date, calendar: Calendar) -> String {
        let currentKeyDate = calendar.date(byAdding: .day, value: -(max(1, windowDays) - 1), to: referenceDate) ?? referenceDate
        return sleepDayKey(for: currentKeyDate, calendar: calendar)
    }
}
