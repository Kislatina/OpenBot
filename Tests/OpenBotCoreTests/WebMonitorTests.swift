import Foundation
import Testing
@testable import OpenBotCore

@Suite("Website Monitor Service & Command Tests")
struct WebMonitorTests {

    private func makeTempStorageURL() -> URL {
        FileManager.default.temporaryDirectory
            .appendingPathComponent("openbot-webmonitor-\(UUID().uuidString)")
            .appendingPathComponent("web_monitors.json")
    }

    private func makeHTTPResponse(url: String, statusCode: Int = 200, headers: [String: String] = [:]) -> HTTPURLResponse {
        HTTPURLResponse(
            url: URL(string: url)!,
            statusCode: statusCode,
            httpVersion: "HTTP/1.1",
            headerFields: headers
        )!
    }

    @Test("Blocks private and loopback hosts against SSRF")
    func blocksPrivateHosts() throws {
        let service = WebMonitorService(storageURL: makeTempStorageURL())
        let blocked = [
            "http://localhost:8080/admin",
            "http://127.0.0.1/secret",
            "http://192.168.1.10/status",
            "http://10.0.0.5/",
            "http://my-mac.local/test"
        ]
        for url in blocked {
            #expect(throws: WebMonitorError.self) {
                try service.createMonitor(from: WebMonitorCreateRequest(name: "Bad", url: url, condition: .contentChanged))
            }
        }
    }

    @Test("Keyword appears triggers with snippet and auto-pauses on notifyOnce")
    func keywordAppearsAndNotifyOnce() async throws {
        final class Box: @unchecked Sendable {
            var html = "<html><body><h1>Concert</h1><p>Tickets coming soon.</p></body></html>"
        }
        let box = Box()
        let url = "https://example.com/tickets"
        let service = WebMonitorService(storageURL: makeTempStorageURL()) { _ in
            (Data(box.html.utf8), self.makeHTTPResponse(url: url))
        }

        let created = try service.createMonitor(from: WebMonitorCreateRequest(
            name: "Tickets",
            url: url,
            condition: .keywordAppears,
            keywords: ["Available", "Buy now"],
            intervalSeconds: 300,
            notifyOnce: true
        ))

        let first = try await service.checkMonitor(id: created.id)
        #expect(!first.triggered)
        #expect(first.monitor.enabled)

        box.html = "<html><body><h1>Concert</h1><p>Seats are now Available! Click to order.</p></body></html>"
        let second = try await service.checkMonitor(id: created.id)
        #expect(second.triggered)
        #expect(second.reason.contains("Available"))
        #expect(second.matchedSnippet?.contains("Available") == true)
        #expect(!second.monitor.enabled) // auto-paused by notifyOnce
        #expect(second.monitor.triggerCount == 1)
    }

    @Test("Keyword disappears triggers when 'Out of Stock' vanishes")
    func keywordDisappears() async throws {
        final class Box: @unchecked Sendable {
            var html = "<html><body><div id='stock'>Currently Out of Stock</div></body></html>"
        }
        let box = Box()
        let url = "https://example.com/gpu"
        let service = WebMonitorService(storageURL: makeTempStorageURL()) { _ in
            (Data(box.html.utf8), self.makeHTTPResponse(url: url))
        }

        let created = try service.createMonitor(from: WebMonitorCreateRequest(
            name: "GPU Restock",
            url: url,
            condition: .keywordDisappears,
            keywords: ["Out of Stock"],
            cssElementID: "stock"
        ))

        let baseline = try await service.checkMonitor(id: created.id)
        #expect(!baseline.triggered)
        #expect(baseline.isBaselineSeed)

        box.html = "<html><body><div id='stock'>In Stock — Ships today</div></body></html>"
        let second = try await service.checkMonitor(id: created.id)
        #expect(second.triggered)
        #expect(second.reason.contains("Out of Stock"))
    }

    @Test("Content changed produces clean line diff and respects HTTP 304")
    func contentChangedAnd304() async throws {
        final class Box: @unchecked Sendable {
            var status = 200
            var html = "<html><body><h1>Changelog</h1><p>Version 1.0 released</p></body></html>"
            var etag = "\"v1\""
        }
        let box = Box()
        let url = "https://example.com/changelog"
        let service = WebMonitorService(storageURL: makeTempStorageURL()) { req in
            if box.status == 304 {
                #expect(req.value(forHTTPHeaderField: "If-None-Match") == "\"v1\"")
                return (Data(), self.makeHTTPResponse(url: url, statusCode: 304))
            }
            return (Data(box.html.utf8), self.makeHTTPResponse(url: url, statusCode: box.status, headers: ["ETag": box.etag]))
        }

        let created = try service.createMonitor(from: WebMonitorCreateRequest(
            name: "Changelog",
            url: url,
            condition: .contentChanged
        ))

        let baseline = try await service.checkMonitor(id: created.id)
        #expect(!baseline.triggered)
        #expect(baseline.isBaselineSeed)

        box.status = 304
        let notMod = try await service.checkMonitor(id: created.id)
        #expect(!notMod.triggered)
        #expect(notMod.notModified304)

        box.status = 200
        box.etag = "\"v2\""
        box.html = "<html><body><h1>Changelog</h1><p>Version 2.0 released with Web Watch</p></body></html>"
        let changed = try await service.checkMonitor(id: created.id)
        #expect(changed.triggered)
        #expect(changed.diffSummary?.contains("+ Version 2.0 released with Web Watch") == true)
        #expect(changed.diffSummary?.contains("- Version 1.0 released") == true)
    }

    @Test("Regex match with numeric threshold detects price drop")
    func regexPriceDrop() async throws {
        final class Box: @unchecked Sendable {
            var html = "<html><body><p>Mac Mini Price: $649</p></body></html>"
        }
        let box = Box()
        let url = "https://example.com/product"
        let service = WebMonitorService(storageURL: makeTempStorageURL()) { _ in
            (Data(box.html.utf8), self.makeHTTPResponse(url: url))
        }

        let created = try service.createMonitor(from: WebMonitorCreateRequest(
            name: "Price Drop",
            url: url,
            condition: .regexMatch,
            regexPattern: #"\$([0-9]+(?:\.[0-9]+)?)"#,
            numericBelow: 500
        ))

        let high = try await service.checkMonitor(id: created.id)
        #expect(!high.triggered)

        box.html = "<html><body><p>Mac Mini Price: $449</p></body></html>"
        let dropped = try await service.checkMonitor(id: created.id)
        #expect(dropped.triggered)
        #expect(dropped.reason.contains("449"))
    }

    @Test("HTTP status change triggers when endpoint comes online (404 -> 200)")
    func statusChange() async throws {
        final class Box: @unchecked Sendable {
            var status = 404
        }
        let box = Box()
        let url = "https://example.com/launch"
        let service = WebMonitorService(storageURL: makeTempStorageURL()) { _ in
            (Data("body".utf8), self.makeHTTPResponse(url: url, statusCode: box.status))
        }

        let created = try service.createMonitor(from: WebMonitorCreateRequest(
            name: "Launch Page",
            url: url,
            condition: .statusChange
        ))

        let first = try await service.checkMonitor(id: created.id)
        #expect(!first.triggered)
        #expect(first.isBaselineSeed)

        box.status = 200
        let second = try await service.checkMonitor(id: created.id)
        #expect(second.triggered)
        #expect(second.reason.contains("404 to 200"))
    }

    @Test("Unified JSON tool payload supports create, list, pause, resume, and delete")
    func toolPayloadCRUD() async throws {
        let url = "https://example.com/news"
        let service = WebMonitorService(storageURL: makeTempStorageURL()) { _ in
            (Data("<html><body>Breaking news</body></html>".utf8), self.makeHTTPResponse(url: url))
        }

        let createRes = await service.handleToolPayload("""
        {"action":"create","name":"News Watch","url":"\(url)","condition":"keyword_appears","keywords":["Breaking"],"interval_minutes":10}
        """)
        #expect(createRes.contains("[WEB_WATCH_CREATED"))
        #expect(createRes.contains("ALREADY TRIGGERED"))

        let monitors = service.allMonitors()
        #expect(monitors.count == 1)
        let id = monitors[0].id

        let listRes = await service.handleToolPayload(#"{"action":"list"}"#)
        #expect(listRes.contains(id))

        let pauseRes = await service.handleToolPayload(#"{"action":"pause","id":"\#(id)"}"#)
        #expect(pauseRes.contains("Paused"))
        #expect(service.monitor(withID: id)?.enabled == false)

        let resumeRes = await service.handleToolPayload(#"{"action":"resume","id":"\#(id)"}"#)
        #expect(resumeRes.contains("Resumed"))
        #expect(service.monitor(withID: id)?.enabled == true)

        let deleteRes = await service.handleToolPayload(#"{"action":"delete","id":"\#(id)"}"#)
        #expect(deleteRes.contains("Deleted"))
        #expect(service.allMonitors().isEmpty)
    }

    @Test("ChatCommandRouter parses /watch subcommands and EventTriggerSource matches webMonitor")
    func routerAndEventBusIntegration() {
        #expect(ChatCommandRouter.parse("/watch") == .webWatch(.list))
        #expect(ChatCommandRouter.parse("/watch add https://example.com release") == .webWatch(.add(url: "https://example.com", keyword: "release")))
        #expect(ChatCommandRouter.parse("/watch https://example.com") == .webWatch(.add(url: "https://example.com", keyword: nil)))
        #expect(ChatCommandRouter.parse("/watch check watch-1234") == .webWatch(.check(id: "watch-1234")))
        #expect(ChatCommandRouter.parse("/watch pause watch-1234") == .webWatch(.pause(id: "watch-1234")))
        #expect(ChatCommandRouter.parse("/watch resume watch-1234") == .webWatch(.resume(id: "watch-1234")))
        #expect(ChatCommandRouter.parse("/watch delete watch-1234") == .webWatch(.delete(id: "watch-1234")))

        #expect(TriggerEventSource.webMonitor.matchesDirectiveSource("web"))
        #expect(TriggerEventSource.webMonitor.matchesDirectiveSource("website"))
        #expect(TriggerEventSource.webMonitor.matchesDirectiveSource("web_watch"))
    }
}
