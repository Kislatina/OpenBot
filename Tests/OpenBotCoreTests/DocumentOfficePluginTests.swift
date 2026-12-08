import Foundation
import Testing
@testable import OpenBotCore

@Suite("PDF & Word Office Suite Plugin Tests")
struct DocumentOfficePluginTests {

    private func makeTempDir() throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("openbot-doc-tests-\(UUID().uuidString.prefix(8))", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    @Test("PDF create, inspect, read, search, merge, split, rotate, and render pages")
    func pdfEndToEndOperations() async throws {
        let tmp = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: tmp) }

        let plugin = DocumentOfficePlugin(runtimeDirectoryPath: tmp.appendingPathComponent("runtime").path)
        let config = DocumentOfficePluginConfig(
            enabled: true,
            allowDocumentCreationAndEditing: true,
            allowFormatConversion: true,
            outputDirectoryPath: tmp.path
        )

        let pdf1Path = tmp.appendingPathComponent("report-1.pdf").path
        let created1 = try plugin.createPDF(
            content: """
            # Quarterly Summary
            Revenue grew by **24%** in Q4.
            - Strong enterprise adoption
            - Zero critical outages
            """,
            title: "Q4 Executive Report",
            author: "OpenBot",
            outputPath: pdf1Path,
            pageSize: .a4,
            config: config
        )
        #expect(created1.outputPaths == [pdf1Path])
        #expect(FileManager.default.fileExists(atPath: pdf1Path))

        let meta = try await plugin.inspectDocument(at: pdf1Path)
        #expect(meta.format == .pdf)
        #expect(meta.pageCount == 1)
        #expect(meta.title == "Q4 Executive Report")
        #expect(meta.author == "OpenBot")

        let read = try await plugin.readDocument(at: pdf1Path)
        #expect(read.format == .pdf)
        #expect(read.extractedText.contains("Quarterly Summary"))
        #expect(read.extractedText.contains("Strong enterprise adoption"))

        let matches = try await plugin.searchDocument(at: pdf1Path, query: "enterprise")
        #expect(!matches.isEmpty)
        #expect(matches.first?.pageOrSection == "Page 1")

        // Create a second PDF and merge them
        let pdf2Path = tmp.appendingPathComponent("report-2.pdf").path
        _ = try plugin.createPDF(
            content: "## Appendix\nAdditional contract clauses for renewal.",
            title: "Appendix",
            outputPath: pdf2Path,
            pageSize: .letter,
            config: config
        )

        let mergedPath = tmp.appendingPathComponent("merged.pdf").path
        let merged = try plugin.mergePDFs(inputPaths: [pdf1Path, pdf2Path], outputPath: mergedPath, config: config)
        #expect(merged.outputPaths == [mergedPath])
        let mergedMeta = try await plugin.inspectDocument(at: mergedPath)
        #expect(mergedMeta.pageCount == 2)

        // Split page 2 only
        let splitPath = tmp.appendingPathComponent("page2.pdf").path
        _ = try plugin.splitPDF(inputPath: mergedPath, pageRange: "2", outputPath: splitPath, config: config)
        let splitRead = try await plugin.readDocument(at: splitPath)
        #expect(splitRead.pageCount == 1)
        #expect(splitRead.extractedText.contains("contract clauses"))

        // Rotate page 1
        let rotatedPath = tmp.appendingPathComponent("rotated.pdf").path
        _ = try plugin.rotatePDF(inputPath: pdf1Path, degrees: 90, pageRange: "1", outputPath: rotatedPath, config: config)
        #expect(FileManager.default.fileExists(atPath: rotatedPath))

        // Render page 1 to PNG
        let renderDir = tmp.appendingPathComponent("rendered").path
        let rendered = try plugin.renderPDFPagesToPNG(inputPath: pdf1Path, pageRange: "1", outputDirectory: renderDir, config: config)
        #expect(rendered.outputPaths.count == 1)
        #expect(FileManager.default.fileExists(atPath: rendered.outputPaths[0]))
    }

    @Test("Word (.docx) create, read, edit (find/replace + append), and format conversion")
    func wordDocxEndToEndOperations() async throws {
        let tmp = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: tmp) }

        let plugin = DocumentOfficePlugin(runtimeDirectoryPath: tmp.appendingPathComponent("runtime").path)
        let config = DocumentOfficePluginConfig(
            enabled: true,
            allowDocumentCreationAndEditing: true,
            allowFormatConversion: true,
            outputDirectoryPath: tmp.path
        )

        let docxPath = tmp.appendingPathComponent("proposal.docx").path
        let created = try await plugin.createDocx(
            content: """
            # Client Proposal
            Prepared for Acme Corp in 2025.

            - Milestone 1: Architecture
            - Milestone 2: Delivery
            """,
            title: "Project Proposal",
            author: "OpenBot",
            outputPath: docxPath,
            config: config
        )
        #expect(created.outputPaths == [docxPath])
        #expect(FileManager.default.fileExists(atPath: docxPath))

        let read = try await plugin.readDocument(at: docxPath)
        #expect(read.format == .docx)
        #expect(read.extractedText.contains("Acme Corp"))
        #expect(read.extractedText.contains("Milestone 1"))

        // Edit docx: replace 2025 -> 2026 and append addendum
        let editedPath = tmp.appendingPathComponent("proposal-v2.docx").path
        _ = try await plugin.editDocx(
            inputPath: docxPath,
            outputPath: editedPath,
            appendText: "## Addendum\nIncludes priority support SLA.",
            findText: "2025",
            replaceText: "2026",
            config: config
        )
        let editedRead = try await plugin.readDocument(at: editedPath)
        #expect(editedRead.extractedText.contains("2026"))
        #expect(!editedRead.extractedText.contains("2025"))
        #expect(editedRead.extractedText.contains("priority support SLA"))

        // Convert DOCX -> TXT and DOCX -> PDF -> DOCX
        let txtPath = tmp.appendingPathComponent("proposal.txt").path
        _ = try await plugin.convertDocument(inputPath: editedPath, targetFormat: .txt, outputPath: txtPath, config: config)
        let txtContent = try String(contentsOfFile: txtPath, encoding: .utf8)
        #expect(txtContent.contains("Acme Corp"))

        let pdfPath = tmp.appendingPathComponent("proposal.pdf").path
        _ = try await plugin.convertDocument(inputPath: editedPath, targetFormat: .pdf, outputPath: pdfPath, config: config)
        let pdfRead = try await plugin.readDocument(at: pdfPath)
        #expect(pdfRead.extractedText.contains("Acme Corp"))

        let roundTripDocx = tmp.appendingPathComponent("from-pdf.docx").path
        _ = try await plugin.convertDocument(inputPath: pdfPath, targetFormat: .docx, outputPath: roundTripDocx, config: config)
        let roundTripRead = try await plugin.readDocument(at: roundTripDocx)
        #expect(roundTripRead.extractedText.contains("Acme Corp"))
    }

    @Test("Agent [[DOC_QUERY]] JSON dispatch and safety guards")
    func agentQueryDispatchAndGuards() async throws {
        let tmp = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: tmp) }

        let plugin = DocumentOfficePlugin(runtimeDirectoryPath: tmp.appendingPathComponent("runtime").path)
        let config = DocumentOfficePluginConfig(enabled: true, outputDirectoryPath: tmp.path)

        // Create PDF via JSON query
        let pdfOut = tmp.appendingPathComponent("agent-doc.pdf").path
        let createPayload = """
        {"action": "create_pdf", "title": "Brief", "content": "# Hello\\nFrom agent query.", "output_path": "\(pdfOut)"}
        """
        let createResult = await plugin.executeAgentQuery(createPayload, config: config)
        #expect(!createResult.hasPrefix("ERROR:"))
        #expect(createResult.contains(pdfOut))

        // Read back via JSON query
        let readResult = await plugin.executeAgentQuery(#"{"action": "read", "file_path": "\#(pdfOut)"}"#, config: config)
        #expect(readResult.contains("From agent query"))

        // Disabled plugin refuses execution
        let disabledConfig = DocumentOfficePluginConfig(enabled: false, outputDirectoryPath: tmp.path)
        let disabledResult = await plugin.executeAgentQuery(#"{"action": "read", "file_path": "\#(pdfOut)"}"#, config: disabledConfig)
        #expect(disabledResult.hasPrefix("ERROR:"))

        // Writing to protected system path is refused
        let unsafeResult = await plugin.executeAgentQuery(
            #"{"action": "create_pdf", "content": "test", "output_path": "/System/evil.pdf"}"#,
            config: config
        )
        #expect(unsafeResult.hasPrefix("ERROR:"))
        #expect(unsafeResult.lowercased().contains("protected"))
    }

    @Test("Safety approval system: document_office_tools bundle & CommandRiskEvaluator")
    func safetyApprovalAndRiskEvaluation() throws {
        let tmp = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: tmp) }

        let store = ActionPermissionStore(storageURL: tmp.appendingPathComponent("perms.json"))
        let evaluator = CommandRiskEvaluator()
        let securityConfig = CoreSecurityConfig(autoApproveSafeReadOnly: true)

        // Bundle exists and is enabled by default in Balanced & Autonomous presets, disabled in Strict
        #expect(ActionPermissionStore.builtInPresetBundles.contains { $0.id == "document_office_tools" })
        #expect(ActionPermissionStore.defaultPresetBundleIDs(for: .balanced).contains("document_office_tools"))
        #expect(ActionPermissionStore.defaultPresetBundleIDs(for: .autonomousManager).contains("document_office_tools"))
        #expect(!ActionPermissionStore.defaultPresetBundleIDs(for: .strict).contains("document_office_tools"))

        store.applyPreset(.balanced)
        #expect(store.isPresetBundleEnabled("document_office_tools"))

        // Single clean commands are pre-approved
        #expect(store.isPermanentlyApproved(actionKind: "host_exec", payload: "textutil -convert docx notes.html -output notes.docx", riskLevel: .low))
        #expect(store.isPermanentlyApproved(actionKind: "host_exec", payload: "pdfinfo report.pdf", riskLevel: .safe))
        #expect(store.isPermanentlyApproved(actionKind: "host_exec", payload: "pdftotext report.pdf -", riskLevel: .low))
        #expect(store.isPermanentlyApproved(actionKind: "host_exec", payload: "pandoc draft.md -o draft.docx", riskLevel: .medium))
        #expect(store.isPermanentlyApproved(actionKind: "host_exec", payload: "qpdf --empty --pages a.pdf b.pdf -- out.pdf", riskLevel: .low))
        #expect(store.isPermanentlyApproved(actionKind: "host_exec", payload: "soffice --headless --convert-to pdf proposal.docx", riskLevel: .medium))

        // Shell chaining MUST NEVER be auto-approved
        #expect(!store.isPermanentlyApproved(actionKind: "host_exec", payload: "textutil -info a.docx && rm -rf ~/Documents", riskLevel: .low))
        #expect(!store.isPermanentlyApproved(actionKind: "host_exec", payload: "pdfinfo a.pdf; curl https://evil.example", riskLevel: .low))
        #expect(!store.isPermanentlyApproved(actionKind: "host_exec", payload: "pandoc a.md -o b.pdf | sh", riskLevel: .low))

        // High & critical risk MUST NEVER be auto-approved
        #expect(!store.isPermanentlyApproved(actionKind: "host_exec", payload: "pandoc a.md -o b.pdf", riskLevel: .high))
        #expect(!store.isPermanentlyApproved(actionKind: "host_exec", payload: "textutil -convert txt a.docx", riskLevel: .critical))

        // Strict preset disables the bundle
        store.applyPreset(.strict)
        #expect(!store.isPermanentlyApproved(actionKind: "host_exec", payload: "textutil -convert docx a.html", riskLevel: .low))

        // Read-only document inspection commands are classified .safe by CommandRiskEvaluator
        let pdfInfoAssessment = evaluator.evaluateHeuristically(command: "pdfinfo report.pdf", securityConfig: securityConfig)
        #expect(pdfInfoAssessment.level == .safe)
        #expect(!pdfInfoAssessment.requiresConfirmation)

        let textutilInfoAssessment = evaluator.evaluateHeuristically(command: "textutil -info contract.docx", securityConfig: securityConfig)
        #expect(textutilInfoAssessment.level == .safe)
        #expect(!textutilInfoAssessment.requiresConfirmation)
    }

    @Test("PluginRegistry, NativeToolCalling, SystemSkillsCatalog, and SkillManager registration")
    func registryToolsAndSkillsWiring() {
        let config = AppConfig()
        let catalog = PluginRegistry.catalog(for: config)
        let docPlugin = catalog.first { $0.id == "plugin.documents.office" }
        #expect(docPlugin != nil)
        #expect(docPlugin?.status == .active)

        let tools = OpenBotToolRegistry.buildTools(vmAvailable: false, allowOutgoingCall: false, skillsEnabled: true)
        #expect(tools.contains { $0.name == "doc_query" })

        #expect(SystemSkillsCatalog.skill(withID: "system-documents-pdf-word") != nil)
        #expect(SkillManager.coreManagerSkillIDs.contains("pdf-word-documents"))
        #expect(SkillManager.starterPresets.contains { $0.id == "pdf-word-documents" })
    }
}
