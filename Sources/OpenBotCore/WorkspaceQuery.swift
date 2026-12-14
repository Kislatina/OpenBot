import Foundation

public struct WorkspaceQuery: Equatable, Sendable {
    public let text: String
    public let caseSensitive: Bool

    public init(_ text: String, caseSensitive: Bool = false) {
        self.text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        self.caseSensitive = caseSensitive
    }

    public func matches(_ value: String) -> Bool {
        text.isEmpty || (caseSensitive ? value.contains(text) : value.localizedStandardContains(text))
    }

    public func adjacent<ID: Equatable>(in ids: [ID], current: ID?, backwards: Bool) -> ID? {
        guard !text.isEmpty, !ids.isEmpty else { return nil }
        guard let current, let index = ids.firstIndex(of: current) else {
            return backwards ? ids.last : ids.first
        }
        return ids[(index + (backwards ? ids.count - 1 : 1)) % ids.count]
    }
}
