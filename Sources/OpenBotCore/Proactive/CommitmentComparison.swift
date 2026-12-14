import Foundation

/// Compare only unambiguous amounts expressed in the same currency. Row numbers refer to
/// the original evidence order. Never infer equivalence of quantities, fees or billing periods.
enum CommitmentComparison {
    private struct Amount {
        let value: Decimal
        let currency: String
        let period: String
    }

    private static func amount(_ text: String) -> Amount? {
        let normalized = text.uppercased().replacingOccurrences(of: "€", with: " EUR ")
        let matches = normalized.matches(of: #/(?:^|[^\d.,])(?:(EUR|USD|GBP|CZK|PLN)\s*([0-9]+(?:[.,][0-9]{1,2})?)|([0-9]+(?:[.,][0-9]{1,2})?)\s*(EUR|USD|GBP|CZK|PLN))(?![\d.,]\d)/#)
        guard matches.count == 1, let match = matches.first, let currency = match.1 ?? match.4,
              let number = match.2 ?? match.3,
              let value = Decimal(string: number.replacingOccurrences(of: ",", with: "."), locale: Locale(identifier: "en_US_POSIX")),
              !CommitmentPlan.contains(normalized, #"\d[ \u00A0]\d{3}|\d\s*[-–]\s*\d|\b(?:from|starting|от)\s+\d"#)
        else { return nil }
        let period = normalized.firstMatch(of: #/(?:PER |/|ЗА |В )(HOUR|MONTH|YEAR|DAY|WEEK|ЧАС|МЕСЯЦ|ГОД|ДЕНЬ|НЕДЕЛЮ)\b/#)
        return Amount(value: value, currency: String(currency), period: period.map { String($0.1) } ?? "")
    }

    static func difference(_ items: [String], goal: String) -> String? {
        let amounts = items.compactMap(amount)
        guard amounts.count == items.count, amounts.count >= 2,
              let low = amounts.indices.min(by: { amounts[$0].value < amounts[$1].value }),
              let high = amounts.indices.max(by: { amounts[$0].value < amounts[$1].value }),
              amounts.allSatisfy({ $0.currency == amounts[low].currency && $0.period == amounts[low].period }) else { return nil }
        let delta = amounts[high].value - amounts[low].value
        var result = delta == 0 ? "Equal quoted amounts." :
            "Quoted difference · #\(high + 1) minus #\(low + 1) = \(delta) \(amounts[low].currency)."
        if let cap = amount(goal), cap.currency == amounts[low].currency, cap.period == amounts[low].period,
           CommitmentPlan.contains(goal, #"(?:up to|at most|не более|до|≤)\s*(?:[0-9]|EUR|GBP|USD|€)"#) {
            let within = amounts.indices.filter { amounts[$0].value <= cap.value }.map { "#\($0 + 1)" }
            result += " Within the stated limit · " + (within.isEmpty ? "none" : within.joined(separator: ", ")) + "."
        }
        return result + " Check that quantities and fees match."
    }
}
