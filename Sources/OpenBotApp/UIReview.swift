#if OPENBOT_UI_REVIEW
import Foundation
import OpenBotCore

/// Used only after the bundle, home and application support checks in OpenBotApp.
@MainActor
enum UIReview {
    static func makeState() throws -> AppState {
        let config = ConfigStore().load()
        let root = URL(fileURLWithPath: NSHomeDirectory()).resolvingSymlinksInPath().path + "/"
        let paths = [config.memoryVaultPlugin.vaultPath, config.skillsPlugin.skillsDirectoryPath,
                     config.agentVMPlugin.sharedWorkspacePath, config.agentVMPlugin.vmStoragePath,
                     config.localVoiceSTTPlugin.runtimeDirectoryPath, config.mediaExchange.inboxDirectoryPath,
                     config.mediaExchange.savedLibraryDirectoryPath]
        guard paths.allSatisfy({ path in
            let expanded = (path as NSString).expandingTildeInPath
            return URL(fileURLWithPath: expanded).standardizedFileURL.resolvingSymlinksInPath().path.hasPrefix(root)
        }) else { throw CocoaError(.fileReadNoPermission) }

        let scheduler = ProactiveLoopScheduler()
        let monitors = WebMonitorService(fetcher: { request in
            // No URLSession requests, even for a manually entered address.
            try await Task.sleep(for: .milliseconds(350))
            guard let url = request.url, url.path != "/offline",
                  let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil,
                                                 headerFields: ["Content-Type": "text/html"]) else {
                throw URLError(.notConnectedToInternet)
            }
            return (Data("<main>Review page. Tickets available. Price: 24.00</main>".utf8), response)
        })
        let samples = ProcessInfo.processInfo.environment["OPENBOT_SAMPLES"] == "1"
        let seed = samples && !UserDefaults.standard.bool(forKey: "sampleScheduleInstalled")
        if seed {
            try seedSchedule(scheduler: scheduler, monitors: monitors)
            _ = try ObsidianVaultPlugin().initializeVault(at: config.memoryVaultPlugin.vaultPath)
            UserDefaults.standard.set(true, forKey: "sampleScheduleInstalled")
        }
        let state = AppState(secretStore: InMemorySecretStore(), proactiveLoopScheduler: scheduler,
                             webMonitorService: monitors)
        if seed {
            for agent in ResidentAgent.presets where !state.residents.contains(where: { $0.name == agent.name }) {
                try state.saveResident(agent, select: false)
            }
            state.directChatMessages = [
                DirectChatMessage(role: .user, content: "Help me prepare for the design review."),
                DirectChatMessage(role: .assistant, content: "I’d start with a short walkthrough of the workspace, then leave time for feedback.\n\n- Show how to switch between agents.\n- Find a setting by name.\n- Check the schedule and open a note.")
            ]
            if ProcessInfo.processInfo.environment["OPENBOT_REVIEW_LONG_CHAT"] == "1" {
                let history = (1...60).flatMap { index in
                    [
                        DirectChatMessage(role: .user, content: "Walkthrough \(index) — what should I check?"),
                        DirectChatMessage(role: .assistant, content: "Review \(index)\n\nCheck the sidebar, open a task and switch back to the conversation.")
                    ]
                }
                state.directChatMessages.insert(contentsOf: history, at: 0)
            }
            DirectChatSessionStore().save(state.directChatMessages)
        }
        return state
    }

    private static func seedSchedule(scheduler: ProactiveLoopScheduler, monitors: WebMonitorService) throws {
        let ledger = try TaskLedgerStore()
        let history = try SessionMemoryStore()
        guard ledger.listTasks(includeCompleted: true).isEmpty, scheduler.allLoops().isEmpty,
              monitors.allMonitors().isEmpty, history.recentProactiveRuns().isEmpty else { return }
        let now = Date()
        let owner = "ui-review"
        let deadline = now.addingTimeInterval(3600)
        let reminder = try scheduler.createLoop(from: .init(name: "Prepare review notes", prompt: "Check the agenda.",
            schedule: .oneShot(fireAt: deadline), actionMode: .simpleReminder), ownerChatID: owner)
        try ledger.createTask(title: reminder.name, details: "Include a short demo of the new controls.",
                              priority: .high, source: "sample", chatID: owner, loopID: reminder.id, dueAt: deadline)
        try ledger.createTask(title: "Check the project timeline", status: .inProgress, source: "sample",
                              dueAt: now.addingTimeInterval(-3600))
        try ledger.createTask(title: "Confirm the meeting room", status: .done, source: "sample")
        let weekly = try scheduler.createLoop(from: .init(name: "Weekly recap", prompt: "Summarize this week.",
            schedule: .daily(hour: 16, minute: 0, weekdays: [6])), ownerChatID: owner)
        let paused = try scheduler.createLoop(from: .init(name: "Inbox check", prompt: "Summarize unread messages.",
            schedule: .interval(seconds: 3600)), ownerChatID: owner)
        try scheduler.setEnabled(id: paused.id, enabled: false)
        history.recordProactiveRun(loopID: weekly.id, loopName: weekly.name, triggerType: "schedule",
            status: "Completed agent turn", preCheckOutput: "Three items ready", resultPreview: "Design review scheduled for Friday.",
            startedAt: now.addingTimeInterval(-1803), finishedAt: now.addingTimeInterval(-1800))
        history.recordProactiveRun(loopID: paused.id, loopName: paused.name, triggerType: "schedule",
            status: "Skipped (no-agent pre-check)", resultPreview: "No unread messages.",
            startedAt: now.addingTimeInterval(-3601), finishedAt: now.addingTimeInterval(-3600))
        history.recordProactiveRun(loopID: weekly.id, loopName: weekly.name, triggerType: "manual",
            status: "Send failed", error: "Sample destination offline.",
            startedAt: now.addingTimeInterval(-7202), finishedAt: now.addingTimeInterval(-7200))
        try monitors.createMonitor(from: .init(name: "Release notes", url: "https://example.org/releases"))
        let tickets = try monitors.createMonitor(from: .init(name: "Concert tickets", url: "https://example.org/tickets",
            condition: .keywordAppears, keywords: ["available"], notifyOnce: true))
        try monitors.setEnabled(id: tickets.id, enabled: false)
    }
}
#endif
