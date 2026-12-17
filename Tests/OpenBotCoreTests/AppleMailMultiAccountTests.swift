import Foundation
import JavaScriptCore
import Testing
@testable import OpenBotCore

@Suite("Apple Mail Multi-Account & Background Lifecycle Tests")
struct AppleMailMultiAccountTests {

    private actor MockMailLifecycle: MailAppLifecycleControlling {
        private var running: Bool
        private(set) var launchHiddenCount = 0
        private(set) var hideCount = 0
        private(set) var quitCount = 0

        init(initiallyRunning: Bool) {
            self.running = initiallyRunning
        }

        func isMailRunning() async -> Bool {
            running
        }

        func launchMailHidden() async throws {
            launchHiddenCount += 1
            running = true
        }

        func hideMail() async {
            hideCount += 1
        }

        func quitMail() async {
            quitCount += 1
            running = false
        }

        func snapshot() -> (running: Bool, launches: Int, hides: Int, quits: Int) {
            (running, launchHiddenCount, hideCount, quitCount)
        }
    }

    private actor RecordingScriptExecutor: AppleScriptExecuting {
        private(set) var scripts: [String] = []
        private let handler: @Sendable (String) throws -> String

        init(handler: @escaping @Sendable (String) throws -> String) {
            self.handler = handler
        }

        func runJXA(_ script: String) async throws -> String {
            scripts.append(script)
            return try handler(script)
        }

        func recordedScripts() -> [String] {
            scripts
        }
    }

    // MARK: - 1. Multi-Account JXA Execution (Inbox, Nested Sent, Filtering, Sound Silencing)

    @Test("Multi-account JXA scans all enabled accounts, skips disabled accounts, attributes account names, and sorts globally by date")
    func multiAccountInboxAndAccountFilter() throws {
        let js = JSContext()!
        js.evaluateScript(#"""
        var _soundState = { newMailSound: "Glass", otherSounds: true, silencedDuringRead: false };
        function makeMsg(id, subject, sender, dateISO, unread, body) {
            return {
                id: () => id,
                subject: () => subject,
                sender: () => sender,
                readStatus: () => !unread,
                dateReceived: () => new Date(dateISO),
                dateSent: () => new Date(dateISO),
                content: () => body
            };
        }
        function Application(name) {
            const workInbox = {
                name: () => "INBOX",
                messages: () => {
                    if (_soundState.newMailSound === "None" && _soundState.otherSounds === false) {
                        _soundState.silencedDuringRead = true;
                    }
                    return [
                        makeMsg(101, "Q4 Budget", "cfo@company.com", "2026-12-10T09:00:00Z", true, "Please review Q4 numbers.")
                    ];
                }
            };
            const workGmailFolder = {
                name: () => "[Gmail]",
                mailboxes: () => [{
                    name: () => "Sent Mail",
                    messages: () => [
                        makeMsg(102, "Client Proposal", "work@company.com", "2026-12-10T11:30:00Z", false, "Sending updated deck.")
                    ]
                }],
                messages: () => []
            };
            const personalInbox = {
                name: () => "INBOX",
                messages: () => [
                    makeMsg(201, "Flight Receipt", "airline@travel.example", "2026-12-10T12:00:00Z", true, "Boarding pass attached.")
                ]
            };
            const personalSent = {
                name: () => "Sent Messages",
                messages: () => [
                    makeMsg(202, "Dinner Tonight", "me@icloud.com", "2026-12-10T08:00:00Z", false, "See you at 7pm.")
                ]
            };
            const disabledInbox = {
                name: () => "INBOX",
                messages: () => [
                    makeMsg(301, "Should Not Appear", "old@legacy.example", "2026-12-10T13:00:00Z", true, "Disabled account.")
                ]
            };

            const mailApp = {
                accounts: () => [
                    {
                        id: () => "acc-work",
                        name: () => "Work",
                        emailAddresses: () => ["work@company.com"],
                        enabled: () => true,
                        mailboxes: () => [workInbox, workGmailFolder]
                    },
                    {
                        id: () => "acc-personal",
                        name: () => "Personal",
                        emailAddresses: () => ["me@icloud.com"],
                        enabled: () => true,
                        mailboxes: () => [personalInbox, personalSent]
                    },
                    {
                        id: () => "acc-disabled",
                        name: () => "Old Legacy",
                        emailAddresses: () => ["old@legacy.example"],
                        enabled: () => false,
                        mailboxes: () => [disabledInbox]
                    }
                ],
                newMailSound: () => _soundState.newMailSound,
                shouldPlayOtherMailSounds: () => _soundState.otherSounds
            };
            Object.defineProperty(mailApp, "newMailSound", {
                get: () => () => _soundState.newMailSound,
                set: (v) => { _soundState.newMailSound = v; }
            });
            Object.defineProperty(mailApp, "shouldPlayOtherMailSounds", {
                get: () => () => _soundState.otherSounds,
                set: (v) => { _soundState.otherSounds = v; }
            });
            return mailApp;
        }
        """#)

        // 1. Fetch all enabled accounts' Inbox with sound silencing enabled
        let inboxScript = AppleConnectorsService.buildFetchAppleMailScript(
            query: nil,
            limit: 10,
            sent: false,
            accountFilter: [],
            silenceSounds: true
        )
        let inboxRaw = js.evaluateScript(inboxScript)?.toString() ?? ""
        #expect(js.exception == nil)
        let inboxMsgs = try AppleConnectorsService.parseAppleMailJSON(inboxRaw)
        #expect(inboxMsgs.count == 2)
        // Sorted globally by date descending: Personal (12:00) before Work (09:00)
        #expect(inboxMsgs[0].subject == "Flight Receipt")
        #expect(inboxMsgs[0].account == "Personal (me@icloud.com)")
        #expect(inboxMsgs[1].subject == "Q4 Budget")
        #expect(inboxMsgs[1].account == "Work (work@company.com)")

        // Verify sounds were silenced during read and restored in finally
        #expect(js.evaluateScript("_soundState.silencedDuringRead")?.toBool() == true)
        #expect(js.evaluateScript("_soundState.newMailSound")?.toString() == "Glass")
        #expect(js.evaluateScript("_soundState.otherSounds")?.toBool() == true)

        // 2. Fetch Sent across multiple accounts including nested [Gmail]/Sent Mail
        let sentScript = AppleConnectorsService.buildFetchAppleMailScript(
            query: nil,
            limit: 10,
            sent: true,
            accountFilter: [],
            silenceSounds: false
        )
        let sentRaw = js.evaluateScript(sentScript)?.toString() ?? ""
        #expect(js.exception == nil)
        let sentMsgs = try AppleConnectorsService.parseAppleMailJSON(sentRaw)
        #expect(sentMsgs.count == 2)
        #expect(sentMsgs[0].subject == "Client Proposal")
        #expect(sentMsgs[0].account == "Work (work@company.com)")
        #expect(sentMsgs[1].subject == "Dinner Tonight")
        #expect(sentMsgs[1].account == "Personal (me@icloud.com)")

        // 3. Filter to a single account by email address
        let filteredScript = AppleConnectorsService.buildFetchAppleMailScript(
            query: nil,
            limit: 10,
            sent: false,
            accountFilter: ["work@company.com"],
            silenceSounds: false
        )
        let filteredRaw = js.evaluateScript(filteredScript)?.toString() ?? ""
        #expect(js.exception == nil)
        let filteredMsgs = try AppleConnectorsService.parseAppleMailJSON(filteredRaw)
        #expect(filteredMsgs.count == 1)
        #expect(filteredMsgs[0].subject == "Q4 Budget")

        // 4. Account discovery script
        let accountsScript = AppleConnectorsService.buildFetchAppleMailAccountsScript(silenceSounds: false)
        let accountsRaw = js.evaluateScript(accountsScript)?.toString() ?? ""
        #expect(js.exception == nil)
        let accounts = try AppleConnectorsService.parseAppleMailAccountsJSON(accountsRaw)
        #expect(accounts.count == 3)
        #expect(accounts[0].name == "Work")
        #expect(accounts[0].primaryEmail == "work@company.com")
        #expect(accounts[2].isEnabled == false)
    }

    // MARK: - 2. Background Burst, Auto-Quit, Passive Mode & Caching

    @Test("Background Burst mode launches Mail.app hidden, silences sounds, and quits immediately if it was not running")
    func backgroundBurstLaunchesHiddenAndAutoQuits() async throws {
        let lifecycle = MockMailLifecycle(initiallyRunning: false)
        let executor = RecordingScriptExecutor { _ in
            """
            [{"id":"apple-mail-1","subject":"Hello","sender":"a@b.com","dateISO":"2026-12-10T10:00:00Z","snippet":"Hi","isUnread":true,"mailbox":"Inbox","account":"Work"}]
            """
        }
        let service = AppleConnectorsService(scriptExecutor: executor, mailLifecycle: lifecycle)

        let messages = try await service.fetchMail(
            lifecycleMode: .backgroundAutoQuit,
            silenceSounds: true,
            cacheTTLSeconds: 120
        )
        #expect(messages.count == 1)
        #expect(messages[0].account == "Work")

        let stateAfterFirst = await lifecycle.snapshot()
        #expect(stateAfterFirst.launches == 1)
        #expect(stateAfterFirst.hides == 1)
        #expect(stateAfterFirst.quits == 1)
        #expect(stateAfterFirst.running == false)
        #expect(await executor.recordedScripts().first?.contains("const silenceSounds = true;") == true)

        // Second call within cache TTL should NOT relaunch Mail.app or execute JXA
        let cached = try await service.fetchMail(
            lifecycleMode: .backgroundAutoQuit,
            silenceSounds: true,
            cacheTTLSeconds: 120
        )
        #expect(cached == messages)
        #expect(await lifecycle.snapshot().launches == 1)
        #expect(await executor.recordedScripts().count == 1)
    }

    @Test("Background Burst mode still quits Mail.app if JXA script fails")
    func backgroundBurstQuitsOnError() async {
        let lifecycle = MockMailLifecycle(initiallyRunning: false)
        let executor = RecordingScriptExecutor { _ in
            throw PersonalConnectorError.appleScriptFailed("Simulated Mail error")
        }
        let service = AppleConnectorsService(scriptExecutor: executor, mailLifecycle: lifecycle)

        do {
            _ = try await service.fetchMail(lifecycleMode: .backgroundAutoQuit, cacheTTLSeconds: 0)
            Issue.record("Expected fetchMail to throw")
        } catch {
            let state = await lifecycle.snapshot()
            #expect(state.launches == 1)
            #expect(state.quits == 1)
            #expect(state.running == false)
        }
    }

    @Test("Already-running Mail.app is never quit and its sound settings are not altered")
    func alreadyRunningMailIsNotQuitOrSilenced() async throws {
        let lifecycle = MockMailLifecycle(initiallyRunning: true)
        let executor = RecordingScriptExecutor { _ in "[]" }
        let service = AppleConnectorsService(scriptExecutor: executor, mailLifecycle: lifecycle)

        _ = try await service.fetchMail(
            lifecycleMode: .backgroundAutoQuit,
            silenceSounds: true,
            cacheTTLSeconds: 0
        )

        let state = await lifecycle.snapshot()
        #expect(state.launches == 0)
        #expect(state.quits == 0)
        #expect(state.running == true)
        #expect(await executor.recordedScripts().first?.contains("const silenceSounds = false;") == true)
    }

    @Test("Passive (onlyWhenRunning) mode never launches Mail.app when closed")
    func passiveModeNeverLaunchesMail() async throws {
        let lifecycle = MockMailLifecycle(initiallyRunning: false)
        let executor = RecordingScriptExecutor { _ in "[]" }
        let service = AppleConnectorsService(scriptExecutor: executor, mailLifecycle: lifecycle)

        let messages = try await service.fetchMail(
            lifecycleMode: .onlyWhenRunning,
            cacheTTLSeconds: 0
        )
        #expect(messages.isEmpty)
        let state = await lifecycle.snapshot()
        #expect(state.launches == 0)
        #expect(state.quits == 0)
        #expect(await executor.recordedScripts().isEmpty)
    }

    // MARK: - 3. Plugin Query Parsing, Summary Formatting & Config Defaults

    @Test("PersonalConnectorsPlugin extracts account: filter from query and formats account badge in summary")
    func pluginAccountQueryAndSummaryFormatting() throws {
        let parsed = PersonalConnectorsPlugin.splitMailQueryAndAccountFilter("account:work@company.com Q4 invoice")
        #expect(parsed.accountFilters == ["work@company.com"])
        #expect(parsed.cleanQuery == "Q4 invoice")

        let onlyAccount = PersonalConnectorsPlugin.splitMailQueryAndAccountFilter("account:Personal")
        #expect(onlyAccount.accountFilters == ["Personal"])
        #expect(onlyAccount.cleanQuery == nil)

        let msg = ConnectorMailMessage(
            id: "apple-mail-9",
            source: .appleMail,
            subject: "Invoice #42",
            sender: "billing@vendor.com",
            snippet: "Amount due",
            isUnread: true,
            mailbox: "Inbox",
            account: "Work (work@company.com)"
        )
        let summary = PersonalConnectorsPlugin.formatMailSummary([msg], warnings: [], query: "invoice")
        #expect(summary.contains("[Apple Mail · Work (work@company.com)]"))

        // Backward-compatible config decoding defaults to backgroundAutoQuit & silenceSounds = true
        let legacyJSON = #"{"enabled":true,"appleMailEnabled":true}"#.data(using: .utf8)!
        let decoded = try JSONDecoder().decode(PersonalConnectorsPluginConfig.self, from: legacyJSON)
        #expect(decoded.appleMailLifecycleMode == .backgroundAutoQuit)
        #expect(decoded.appleMailSilenceSoundsDuringFetch == true)
        #expect(decoded.appleMailAccountFilter.isEmpty)
        #expect(decoded.appleMailBackgroundPollMinutes == 20)
    }
}
