import OpenBotCore
import SwiftUI

enum MonitorFilter: String, CaseIterable {
    case all = "All"
    case enabled = "Enabled"
    case paused = "Paused"
    case errors = "Errors"

    func includes(_ monitor: WebMonitorRule) -> Bool {
        switch self {
        case .all: true
        case .enabled: monitor.enabled
        case .paused: !monitor.enabled
        case .errors: monitor.lastError != nil
        }
    }
}

struct WebsiteMonitors: View {
    @Environment(AppState.self) private var state

    var body: some View {
        @Bindable var navigation = state.schedule
        let query = navigation.monitorSearch.trimmingCharacters(in: .whitespacesAndNewlines)
        let monitors = state.webMonitors.filter { monitor in
            navigation.monitorFilter.includes(monitor) && (query.isEmpty ||
                [monitor.name, monitor.url, monitor.id, monitor.condition.displayName, monitor.conditionSummary,
                 monitor.lastStatusMessage, monitor.lastError].contains { $0?.localizedStandardContains(query) == true })
        }
        // Keep the row under the pointer when the user pauses, resumes or checks it.
        .sorted { $0.createdAt == $1.createdAt ? $0.id < $1.id : $0.createdAt > $1.createdAt }
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                OBSearchField(placeholder: "Search monitors and URLs", text: $navigation.monitorSearch)
                    .frame(maxWidth: 360)
                Spacer(minLength: 0)
                Picker("Monitor status", selection: $navigation.monitorFilter) {
                    ForEach(MonitorFilter.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }
                .labelsHidden().accessibilityLabel("Monitor status").fixedSize()
                ScheduleDeliveryMenu()
            }
            .padding(.horizontal, 20).padding(.vertical, 12)
            Divider()
            if state.webMonitors.isEmpty {
                ContentUnavailableView {
                    Label("No Website Monitors", systemImage: "globe")
                } description: {
                    Text("Watch a public page for keywords, price changes, new content or an HTTP status change.")
                } actions: {
                    Button("New Website Monitor", systemImage: "plus") { navigation.editor = .monitor(nil) }
                        .buttonStyle(.borderedProminent)
                }
            } else if monitors.isEmpty {
                ContentUnavailableView {
                    Label("No Matching Monitors", systemImage: "magnifyingglass")
                } actions: {
                    Button("Clear Filters") { navigation.monitorSearch = ""; navigation.monitorFilter = .all }
                }
            } else {
                ScheduleActionList(title: "Website monitors", items: monitors) { monitor in
                    WebsiteMonitorRow(monitor: monitor)
                }
            }
        }
    }
}

private struct WebsiteMonitorRow: View {
    @Environment(AppState.self) private var state
    let monitor: WebMonitorRule
    @State private var expanded = false
    @State private var deleting = false

    private var checking: Bool { state.checkingMonitorIDs.contains(monitor.id) }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                VStack(alignment: .leading, spacing: 5) {
                    Label(monitor.name, systemImage: monitor.condition.sfSymbol)
                        .font(.headline).accessibilityAddTraits(.isHeader)
                    Text(monitor.url).font(.callout).foregroundStyle(.secondary).textSelection(.enabled)
                        .lineLimit(expanded ? nil : 1).truncationMode(.middle).help(monitor.url)
                }
                Spacer(minLength: 4)
                if checking {
                    ProgressView("Checking…").controlSize(.small)
                } else {
                    Button("Check Now", systemImage: "arrow.clockwise") { state.checkWebMonitorNow(id: monitor.id) }
                        .controlSize(.small).buttonStyle(.bordered)
                        .accessibilityLabel("Check \(monitor.name) now")
                        .help("Check this page now, bypassing the alert cooldown")
                }
                Button(monitor.enabled ? "Pause" : "Resume", systemImage: monitor.enabled ? "pause.fill" : "play.fill") {
                    state.toggleWebMonitor(id: monitor.id, enabled: !monitor.enabled)
                }
                .disabled(checking)
                .labelStyle(.iconOnly).buttonStyle(.borderless)
                .accessibilityLabel("\(monitor.enabled ? "Pause" : "Resume") \(monitor.name)")
                .help(monitor.enabled ? "Pause monitor" : "Resume monitor")
                Menu("Monitor Actions", systemImage: "ellipsis.circle") { actions }
                    .labelStyle(.iconOnly).menuStyle(.borderlessButton).menuIndicator(.hidden)
                    .fixedSize().accessibilityLabel("Actions for \(monitor.name)").help("Monitor actions")
            }
            Text(monitor.conditionSummary).textSelection(.enabled).lineLimit(expanded ? nil : 2)
            if let error = monitor.lastError {
                Label(error, systemImage: "exclamationmark.triangle")
                    .foregroundStyle(OBColor.critical).lineLimit(expanded ? nil : 2).textSelection(.enabled)
            } else if let result = monitor.lastStatusMessage, !result.isEmpty, result != "Paused", result != "Resumed" {
                Text(result).foregroundStyle(.secondary).lineLimit(expanded ? nil : 2)
            }
            DisclosureGroup(isExpanded: $expanded) {
                VStack(alignment: .leading, spacing: 7) {
                    detail("Monitor ID", value: monitor.id)
                    detail("Checks", value: monitor.checkCount.formatted())
                    detail("Alerts", value: monitor.triggerCount.formatted())
                    if let status = monitor.lastHTTPStatus { detail("HTTP status", value: String(status)) }
                    if let checked = monitor.lastCheckedAt {
                        detail("Last checked", value: checked.formatted(date: .abbreviated, time: .shortened))
                    }
                    if let alert = monitor.lastTriggeredAt {
                        detail("Last alert", value: alert.formatted(date: .abbreviated, time: .shortened))
                    }
                    if let next = monitor.nextCheckAt, monitor.enabled {
                        detail("Scheduled check", value: next.formatted(date: .abbreviated, time: .shortened))
                    }
                    if let match = monitor.lastRegexValue { detail("Last value", value: match) }
                    if !monitor.lastMatchedKeywords.isEmpty {
                        detail("Matched", value: monitor.lastMatchedKeywords.joined(separator: ", "))
                    }
                }
                .font(.callout).monospacedDigit().textSelection(.enabled).padding(.top, 6)
            } label: {
                Label(summary, systemImage: monitor.enabled ? "clock" : "pause.circle")
                    .font(.callout).foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 12).padding(.horizontal, 6)
        .contextMenu { actions }
        .confirmationDialog("Delete “\(monitor.name)”?", isPresented: $deleting, titleVisibility: .visible) {
            Button("Delete Monitor", role: .destructive) { state.deleteWebMonitor(id: monitor.id) }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This stops checks and removes the saved page comparison. Pause the monitor to keep it for later.")
        }
    }

    private func detail(_ name: String, value: String) -> some View {
        LabeledContent(name, value: value)
            .accessibilityElement(children: .combine)
    }

    private var summary: String {
        var fields = [monitor.enabled ? "Enabled" : "Paused", monitor.intervalSummary]
        if monitor.notifyOnce { fields.append("Notify once") }
        if monitor.analyzeWithAgent { fields.append("AI analysis") }
        if monitor.respectQuietHours { fields.append("Quiet hours") }
        return fields.joined(separator: " · ")
    }

    @ViewBuilder private var actions: some View {
        Button("Edit Monitor…", systemImage: "pencil") { state.schedule.editor = .monitor(monitor) }
            .disabled(checking)
        Button("Copy URL", systemImage: "link") {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(monitor.url, forType: .string)
        }
        Divider()
        Button("Delete Monitor…", systemImage: "trash", role: .destructive) { deleting = true }
            .disabled(checking)
    }
}

private struct MonitorDraft: Equatable {
    var url: String
    var name: String
    var condition: WebMonitorCondition
    var keywords: String
    var matchAll: Bool
    var caseSensitive: Bool
    var regex: String
    var above: String
    var below: String
    var interval: String
    var cooldown: String
    var once: Bool
    var analyze: Bool
    var instructions: String
    var quiet: Bool
    var element: String
    var startMarker: String
    var endMarker: String

    init(_ rule: WebMonitorRule?) {
        url = rule?.url ?? ""
        name = rule?.name ?? ""
        condition = rule?.condition ?? .keywordAppears
        keywords = rule?.keywords.joined(separator: ", ") ?? ""
        matchAll = rule?.matchAllKeywords ?? false
        caseSensitive = rule?.caseSensitive ?? false
        regex = rule?.regexPattern ?? ""
        above = rule?.numericAbove.map { String($0) } ?? ""
        below = rule?.numericBelow.map { String($0) } ?? ""
        interval = String((rule?.intervalSeconds ?? 900) / 60)
        cooldown = String((rule?.cooldownSeconds ?? 3600) / 60)
        once = rule?.notifyOnce ?? false
        analyze = rule?.analyzeWithAgent ?? false
        instructions = rule?.agentInstructions ?? ""
        quiet = rule?.respectQuietHours ?? true
        element = rule?.cssElementID ?? ""
        startMarker = rule?.scopeMarkerStart ?? ""
        endMarker = rule?.scopeMarkerEnd ?? ""
    }

    var usesKeywords: Bool { condition == .keywordAppears || condition == .keywordDisappears }
    var validURL: Bool { (try? WebMonitorService.validatePublicURL(url)) != nil }

    var ready: Bool {
        validURL &&
            (!usesKeywords || !keywordList.isEmpty) &&
            (condition != .regexMatch || !regex.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
    }

    private var keywordList: [String] {
        keywords.split(separator: ",").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
    }

    func request(original: WebMonitorRule?) throws -> WebMonitorCreateRequest {
        func seconds(_ text: String, previous: Int?) throws -> Int {
            // An imported rule can use seconds that are not a whole number of minutes.
            if let previous, text == String(previous / 60) { return previous }
            guard let value = Int(text.trimmingCharacters(in: .whitespaces)), (1...525600).contains(value) else {
                throw WebMonitorError.invalidCondition("Enter a whole number of minutes from 1 to 525600.")
            }
            return value * 60
        }
        func threshold(_ text: String) throws -> Double? {
            let input = text.trimmingCharacters(in: .whitespaces)
            guard !input.isEmpty else { return nil }
            guard let value = Double(input.replacingOccurrences(of: ",", with: ".")), value.isFinite else {
                throw WebMonitorError.invalidCondition("Enter a number for each threshold or leave it blank.")
            }
            return value
        }
        let pattern = condition == .regexMatch
        let terms = original?.keywords.joined(separator: ", ") == keywords ? original?.keywords ?? [] : keywordList
        return try WebMonitorCreateRequest(
            name: name, url: url, condition: condition,
            keywords: usesKeywords ? terms : [], matchAllKeywords: usesKeywords && matchAll,
            caseSensitive: (usesKeywords || pattern) && caseSensitive, regexPattern: pattern ? regex : nil,
            cssElementID: element, scopeMarkerStart: startMarker, scopeMarkerEnd: endMarker,
            numericBelow: pattern ? threshold(below) : nil, numericAbove: pattern ? threshold(above) : nil,
            intervalSeconds: seconds(interval, previous: original?.intervalSeconds),
            cooldownSeconds: seconds(cooldown, previous: original?.cooldownSeconds),
            notifyOnce: once, analyzeWithAgent: analyze, agentInstructions: instructions, respectQuietHours: quiet
        )
    }
}

struct MonitorEditor: View {
    @Environment(AppState.self) private var state
    private let rule: WebMonitorRule?
    private let initial: MonitorDraft
    @State private var draft: MonitorDraft
    @FocusState private var focused: Bool

    init(rule: WebMonitorRule?) {
        self.rule = rule
        initial = MonitorDraft(rule)
        _draft = State(initialValue: initial)
    }

    var body: some View {
        ScheduleForm(title: rule == nil ? "New Website Monitor" : "Edit Website Monitor",
                     action: rule == nil ? "Create Monitor" : "Save Changes", changed: draft != initial,
                     valid: draft.ready, height: 580, save: save) {
            Section {
                TextField("URL", text: $draft.url, prompt: Text("https://example.com")).focused($focused)
                    .autocorrectionDisabled()
                TextField("Name", text: $draft.name, prompt: Text("Optional"))
            } footer: {
                if !draft.url.isEmpty && !draft.validURL {
                    Label("Enter a public HTTP or HTTPS address, such as https://example.com.",
                          systemImage: "exclamationmark.triangle")
                        .foregroundStyle(OBColor.critical)
                } else {
                    Text("Active monitors check the page when you add it or change the matching rule.")
                }
            }
            Section("Watch for") {
                Picker("Condition", selection: $draft.condition) {
                    ForEach(WebMonitorCondition.allCases) { Text($0.displayName).tag($0) }
                }
                if draft.usesKeywords {
                    TextField("Keywords", text: $draft.keywords, prompt: Text("Available, in stock"), axis: .vertical)
                    Toggle("Require all keywords", isOn: $draft.matchAll)
                } else if draft.condition == .regexMatch {
                    TextField("Regular expression", text: $draft.regex, prompt: Text("Price: ([0-9.]+)"))
                        .font(.body.monospaced()).autocorrectionDisabled()
                    TextField("Value above", text: $draft.above, prompt: Text("Optional"))
                    TextField("Value below", text: $draft.below, prompt: Text("Optional"))
                }
                if draft.usesKeywords || draft.condition == .regexMatch {
                    Toggle("Match case", isOn: $draft.caseSensitive)
                }
            }
            Section("Timing and alerts") {
                TextField("Check every (minutes)", text: $draft.interval)
                TextField("Alert cooldown (minutes)", text: $draft.cooldown)
                Toggle("Respect quiet hours", isOn: $draft.quiet)
                Toggle("Pause after the first alert", isOn: $draft.once)
                Toggle("Analyze with AI (uses tokens)", isOn: $draft.analyze)
                if draft.analyze {
                    TextField("Instructions", text: $draft.instructions, prompt: Text("Optional"), axis: .vertical)
                        .lineLimit(2...5)
                }
            }
            if draft.condition != .statusChange {
                Section {
                    DisclosureGroup("Limit to part of the page") {
                        TextField("Element ID", text: $draft.element)
                        TextField("Start marker", text: $draft.startMarker)
                        TextField("End marker", text: $draft.endMarker)
                    }
                }
            }
        }
        .onAppear { focused = true }
    }

    private func save() async throws {
        try await state.saveWebMonitor(id: rule?.id, request: draft.request(original: rule))
        if rule == nil {
            state.schedule.monitorSearch = ""
            state.schedule.monitorFilter = .all
        }
    }
}
