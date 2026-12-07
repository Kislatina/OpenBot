import Foundation
import Testing
@testable import OpenBotCore

@Suite("Webhook Receiver & No-Agent Pre-Check Tests")
struct WebhookAndPreCheckTests {

    @Test("ProactiveLoopCreateRequest parses webhook schedule, pre_check_command, and webhook_secret")
    func testWebhookAndPreCheckParsing() throws {
        let raw = """
        ```json
        {
          "name": "GitHub CI Alert",
          "prompt": "Analyze the failed workflow payload and notify me",
          "schedule_type": "webhook",
          "webhook_slug": "GitHub CI!",
          "pre_check_command": "echo alert",
          "webhook_secret": "s3cr3t"
        }
        ```
        """
        let req = try ProactiveLoopCreateRequest.parse(from: raw).get()
        #expect(req.schedule == .webhook(slug: "github-ci"))
        #expect(req.preCheckCommand == "echo alert")
        #expect(req.webhookSecret == "s3cr3t")
        #expect(req.schedule.summary == "webhook /webhooks/github-ci")
    }

    @Test("ProactiveLoopScheduler claims webhook loops by slug and never fires them on timer ticks")
    func testSchedulerWebhookClaiming() throws {
        let tempURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("openbot-webhook-sched-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: tempURL) }

        let scheduler = ProactiveLoopScheduler(storageURL: tempURL)
        let req = try ProactiveLoopCreateRequest.parse(from: """
        {"name": "Deploy Hook", "prompt": "Summarize deploy", "schedule_type": "webhook", "slug": "deploy-prod"}
        """).get()
        let loop = try scheduler.createLoop(from: req, ownerChatID: "777")
        #expect(loop.nextRunAt == nil)

        let noQuiet = QuietHoursConfig(enabled: false)

        // Timer poll should not claim webhook loops
        let dueOnTimer = scheduler.claimDueLoops(quietHours: noQuiet, verifiedOwnerID: 777)
        #expect(dueOnTimer.isEmpty)

        // Webhook event with wrong slug does not match
        #expect(scheduler.claimForWebhook(slug: "other", quietHours: noQuiet, verifiedOwnerID: 777).isEmpty)

        // Quiet hours enabled during quiet window blocks non-critical webhook
        let alwaysQuiet = QuietHoursConfig(enabled: true, startHour: 0, endHour: 23, allowCriticalCalls: false)
        let quietHourDate = Calendar.current.date(bySettingHour: 12, minute: 0, second: 0, of: Date())!
        #expect(scheduler.claimForWebhook(slug: "deploy-prod", now: quietHourDate, quietHours: alwaysQuiet, verifiedOwnerID: 777).isEmpty)

        // Webhook event with matching slug claims the loop
        let claimed = scheduler.claimForWebhook(slug: "deploy-prod", quietHours: noQuiet, verifiedOwnerID: 777)
        #expect(claimed.count == 1)
        #expect(claimed.first?.id == loop.id)

        // Overlap prevention: claiming again while in-flight returns empty
        #expect(scheduler.claimForWebhook(slug: "deploy-prod", quietHours: noQuiet, verifiedOwnerID: 777).isEmpty)

        scheduler.completeRun(id: loop.id, succeeded: true, status: "Done")
        // After completion, webhook loop stays enabled and ready for the next event
        let reloaded = scheduler.loop(withID: loop.id)
        #expect(reloaded?.enabled == true)
        #expect(reloaded?.runCount == 1)
        #expect(reloaded?.nextRunAt == nil)
    }

    @Test("ProactivePreCheckEvaluator triggers on non-empty stdout, skips empty/non-zero, and blocks dangerous commands")
    func testPreCheckEvaluator() async {
        let evaluator = ProactivePreCheckEvaluator(timeoutSeconds: 5)

        let triggered = await evaluator.evaluate(command: "echo 'price dropped 10%'")
        #expect(triggered == .triggered(output: "price dropped 10%"))

        let emptySkipped = await evaluator.evaluate(command: "echo ''")
        if case .skipped = emptySkipped {
            // Expected zero-token skip
        } else {
            Issue.record("Expected .skipped for empty stdout, got \(emptySkipped)")
        }

        let nonZeroSkipped = await evaluator.evaluate(command: "false")
        if case .skipped = nonZeroSkipped {
            // Expected zero-token skip
        } else {
            Issue.record("Expected .skipped for non-zero exit code, got \(nonZeroSkipped)")
        }

        let blockedDangerous = await evaluator.evaluate(command: "sudo ls /")
        if case .blocked = blockedDangerous {
            // Expected block
        } else {
            Issue.record("Expected .blocked for sudo, got \(blockedDangerous)")
        }

        let blockedMutating = await evaluator.evaluate(command: "echo hi > /tmp/should_not_write")
        if case .blocked = blockedMutating {
            // Expected block
        } else {
            Issue.record("Expected .blocked for file redirection, got \(blockedMutating)")
        }
    }

    @Test("WebhookReceiver serves /health, enforces secret auth, and dispatches POST /webhooks/<slug>")
    func testWebhookReceiverHTTP() async throws {
        let receiver = WebhookReceiver(globalSecret: "top-secret-token")
        let captured = CapturedWebhookBox()

        let port = try await receiver.start(port: 0) { event in
            captured.store(event)
            return WebhookDispatchResult(
                statusCode: 202,
                message: "Accepted for \(event.slug)",
                triggeredLoopIDs: ["loop-123"]
            )
        }
        defer { receiver.stop() }
        #expect(port > 0)

        // 1. Health check
        let healthURL = URL(string: "http://127.0.0.1:\(port)/health")!
        let (healthData, healthResp) = try await URLSession.shared.data(from: healthURL)
        let healthHTTP = try #require(healthResp as? HTTPURLResponse)
        #expect(healthHTTP.statusCode == 200)
        #expect(String(data: healthData, encoding: .utf8)?.contains("openbot-webhooks") == true)

        // 2. Unauthorized POST without token -> 401
        let hookURL = URL(string: "http://127.0.0.1:\(port)/webhooks/github-ci")!
        var unauthReq = URLRequest(url: hookURL)
        unauthReq.httpMethod = "POST"
        unauthReq.httpBody = Data(#"{"status":"failed"}"#.utf8)
        let (_, unauthResp) = try await URLSession.shared.data(for: unauthReq)
        let unauthHTTP = try #require(unauthResp as? HTTPURLResponse)
        #expect(unauthHTTP.statusCode == 401)

        // 3. Authorized POST with Bearer token -> 202
        var authReq = URLRequest(url: hookURL)
        authReq.httpMethod = "POST"
        authReq.setValue("Bearer top-secret-token", forHTTPHeaderField: "Authorization")
        authReq.setValue("application/json", forHTTPHeaderField: "Content-Type")
        authReq.httpBody = Data(#"{"repo":"OpenBot","status":"failed"}"#.utf8)
        let (authData, authResp) = try await URLSession.shared.data(for: authReq)
        let authHTTP = try #require(authResp as? HTTPURLResponse)
        #expect(authHTTP.statusCode == 202)
        #expect(String(data: authData, encoding: .utf8)?.contains("loop-123") == true)

        let event = captured.load()
        #expect(event?.slug == "github-ci")
        #expect(event?.body.contains("OpenBot") == true)
    }
}

private final class CapturedWebhookBox: @unchecked Sendable {
    private let lock = NSLock()
    private var event: WebhookEvent?

    func store(_ event: WebhookEvent) {
        lock.lock()
        self.event = event
        lock.unlock()
    }

    func load() -> WebhookEvent? {
        lock.lock()
        defer { lock.unlock() }
        return event
    }
}
