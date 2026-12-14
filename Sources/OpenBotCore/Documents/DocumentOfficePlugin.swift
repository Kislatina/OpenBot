import AppKit
import CoreGraphics
import CoreText
import Foundation
import PDFKit

/// Modular PDF & Word Office Suite plugin for OpenBot.
///
/// Works out-of-the-box on macOS with zero extra dependencies using Apple `PDFKit`, `CoreGraphics`/`CoreText`,
/// and `/usr/bin/textutil` (plus native OOXML fallback for `.xlsx`/`.pptx`).
/// Optionally upgrades with an isolated Python Office runtime (`python-docx`, `pypdf`, `pdfplumber`,
/// `reportlab`, `openpyxl`, `python-pptx`) for rich table extraction and high-fidelity Word editing.
public final class DocumentOfficePlugin: Sendable {
    public let runtimeDirectoryPath: String

    public init(runtimeDirectoryPath: String = DocumentOfficePlugin.defaultRuntimePath()) {
        self.runtimeDirectoryPath = runtimeDirectoryPath
    }

    public static func defaultRuntimePath() -> String {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support")
        return appSupport
            .appendingPathComponent("OpenBot", isDirectory: true)
            .appendingPathComponent("plugins", isDirectory: true)
            .appendingPathComponent("document-office", isDirectory: true)
            .path
    }

    public func venvDirectory() -> URL {
        URL(fileURLWithPath: runtimeDirectoryPath, isDirectory: true)
            .appendingPathComponent(".venv", isDirectory: true)
    }

    public func venvPythonURL() -> URL {
        venvDirectory().appendingPathComponent("bin/python3")
    }

    // MARK: - Environment Inspection & Optional Python Runtime Installer

    public func inspectEnvironment() -> DocumentEnvironmentStatus {
        let fm = FileManager.default
        let venvPy = venvPythonURL()
        let venvInstalled = fm.isExecutableFile(atPath: venvPy.path)

        let textutilPath = findExecutable(named: "textutil", extraCandidates: ["/usr/bin/textutil"])
        let pandocPath = findExecutable(named: "pandoc", extraCandidates: [
            "/opt/homebrew/bin/pandoc",
            "/usr/local/bin/pandoc"
        ])
        let sofficePath = findExecutable(named: "soffice", extraCandidates: [
            "/Applications/LibreOffice.app/Contents/MacOS/soffice",
            "/opt/homebrew/bin/soffice",
            "/usr/local/bin/soffice"
        ])
        let pdftotextPath = findExecutable(named: "pdftotext", extraCandidates: [
            "/opt/homebrew/bin/pdftotext",
            "/usr/local/bin/pdftotext"
        ])
        let qpdfPath = findExecutable(named: "qpdf", extraCandidates: [
            "/opt/homebrew/bin/qpdf",
            "/usr/local/bin/qpdf"
        ])
        let uvPath = findExecutable(named: "uv", extraCandidates: [
            "/opt/homebrew/bin/uv",
            "/usr/local/bin/uv",
            fm.homeDirectoryForCurrentUser.appendingPathComponent(".local/bin/uv").path,
            fm.homeDirectoryForCurrentUser.appendingPathComponent(".cargo/bin/uv").path
        ])
        let pythonPath = findExecutable(named: "python3", extraCandidates: [
            "/opt/homebrew/bin/python3",
            "/usr/local/bin/python3",
            "/usr/bin/python3"
        ])

        var pythonDocx = false
        var pypdf = false
        var reportlab = false
        var openpyxl = false
        var pythonPptx = false

        if venvInstalled {
            let sitePackages = findSitePackagesDirectory(in: venvDirectory())
            if let sitePackages {
                pythonDocx = fm.fileExists(atPath: sitePackages.appendingPathComponent("docx").path)
                pypdf = fm.fileExists(atPath: sitePackages.appendingPathComponent("pypdf").path)
                reportlab = fm.fileExists(atPath: sitePackages.appendingPathComponent("reportlab").path)
                openpyxl = fm.fileExists(atPath: sitePackages.appendingPathComponent("openpyxl").path)
                pythonPptx = fm.fileExists(atPath: sitePackages.appendingPathComponent("pptx").path)
            }
        }

        return DocumentEnvironmentStatus(
            pdfKitAvailable: true,
            textutilPath: textutilPath,
            pandocPath: pandocPath,
            sofficePath: sofficePath,
            pdftotextPath: pdftotextPath,
            qpdfPath: qpdfPath,
            uvPath: uvPath,
            pythonPath: pythonPath,
            venvInstalled: venvInstalled,
            pythonDocxInstalled: pythonDocx,
            pypdfInstalled: pypdf,
            reportlabInstalled: reportlab,
            openpyxlInstalled: openpyxl,
            pythonPptxInstalled: pythonPptx
        )
    }

    /// Creates an isolated Python environment and installs `python-docx`, `pypdf`, `pdfplumber`, `reportlab`, `openpyxl`, `python-pptx`.
    public func installRuntime(
        onLog: (@Sendable (String) -> Void)? = nil
    ) async throws -> DocumentEnvironmentStatus {
        let env = inspectEnvironment()
        guard env.uvPath != nil || env.pythonPath != nil else {
            throw DocumentOfficePluginError.missingPythonOrUV
        }

        let fm = FileManager.default
        let runtimeDir = URL(fileURLWithPath: runtimeDirectoryPath, isDirectory: true)
        try fm.createDirectory(at: runtimeDir, withIntermediateDirectories: true)

        let venvDir = venvDirectory()
        let venvPy = venvPythonURL()
        let packages = ["python-docx", "pypdf", "pdfplumber", "reportlab", "openpyxl", "python-pptx"]

        if let uv = env.uvPath {
            if !fm.isExecutableFile(atPath: venvPy.path) {
                onLog?("Creating isolated Document & Office Python environment with uv...")
                _ = try await runProcess(executable: uv, arguments: ["venv", venvDir.path], onOutput: onLog)
            }
            onLog?("Installing/updating Office Python packages (\(packages.joined(separator: ", ")))...")
            _ = try await runProcess(
                executable: uv,
                arguments: ["pip", "install", "--python", venvPy.path, "-U"] + packages,
                onOutput: onLog
            )
        } else if let python = env.pythonPath {
            if !fm.isExecutableFile(atPath: venvPy.path) {
                onLog?("Creating isolated Document & Office venv with python3...")
                _ = try await runProcess(executable: python, arguments: ["-m", "venv", venvDir.path], onOutput: onLog)
            }
            onLog?("Installing/updating Office Python packages with pip...")
            _ = try await runProcess(
                executable: venvPy.path,
                arguments: ["-m", "pip", "install", "-U"] + packages,
                onOutput: onLog
            )
        }

        onLog?("PDF & Word Office Python runtime is ready.")
        return inspectEnvironment()
    }

    // MARK: - Inspect Metadata

    public func inspectDocument(at rawPath: String) async throws -> DocumentMetadata {
        let path = expandPath(rawPath)
        guard !ProtectedHostShell.overlapsTelegram(URL(fileURLWithPath: path)) else { throw DocumentOfficePluginError.fileNotFound(path) }
        let fm = FileManager.default
        guard fm.fileExists(atPath: path) else {
            throw DocumentOfficePluginError.fileNotFound(path)
        }
        guard let format = DocumentFormat.detect(fromPath: path) else {
            throw DocumentOfficePluginError.unsupportedFormat(URL(fileURLWithPath: path).pathExtension)
        }

        let attrs = (try? fm.attributesOfItem(atPath: path)) ?? [:]
        let size = (attrs[.size] as? NSNumber)?.int64Value ?? 0

        if format == .pdf {
            guard let pdf = PDFDocument(url: URL(fileURLWithPath: path)) else {
                throw DocumentOfficePluginError.pdfLoadFailed(path)
            }
            let docAttrs = pdf.documentAttributes ?? [:]
            let title = docAttrs[PDFDocumentAttribute.titleAttribute] as? String
            let author = docAttrs[PDFDocumentAttribute.authorAttribute] as? String
            let subject = docAttrs[PDFDocumentAttribute.subjectAttribute] as? String
            let creator = docAttrs[PDFDocumentAttribute.creatorAttribute] as? String
            let outline = extractOutlineItems(from: pdf.outlineRoot, maxItems: 30)

            var wordEstimate = 0
            let samplePages = min(pdf.pageCount, 30)
            for idx in 0..<samplePages {
                if let text = pdf.page(at: idx)?.string {
                    wordEstimate += text.split(whereSeparator: \.isWhitespace).count
                }
            }
            if pdf.pageCount > samplePages && samplePages > 0 {
                wordEstimate = Int(Double(wordEstimate) * Double(pdf.pageCount) / Double(samplePages))
            }

            return DocumentMetadata(
                filePath: path,
                format: .pdf,
                fileSizeBytes: size,
                pageCount: pdf.pageCount,
                title: nonEmpty(title),
                author: nonEmpty(author),
                subject: nonEmpty(subject),
                creator: nonEmpty(creator),
                isEncrypted: pdf.isEncrypted,
                wordCountEstimate: wordEstimate,
                outlineItems: outline
            )
        }

        // Non-PDF documents: read text to estimate word count + optional textutil -info
        var notes: [String] = []
        if [.docx, .doc, .rtf, .odt, .html].contains(format),
           let textutil = findExecutable(named: "textutil", extraCandidates: ["/usr/bin/textutil"]) {
            if let infoOut = try? await runProcess(executable: textutil, arguments: ["-info", path]) {
                let cleaned = infoOut.trimmingCharacters(in: .whitespacesAndNewlines)
                if !cleaned.isEmpty {
                    notes.append(cleaned)
                }
            }
        }

        let readResult = try? await readDocument(at: path, maxChars: 120_000)
        let wordCount = readResult.map { $0.extractedText.split(whereSeparator: \.isWhitespace).count }

        return DocumentMetadata(
            filePath: path,
            format: format,
            fileSizeBytes: size,
            pageCount: readResult?.pageCount,
            wordCountEstimate: wordCount,
            extraNotes: notes
        )
    }

    // MARK: - Read Document Text

    public func readDocument(
        at rawPath: String,
        pageRange: String? = nil,
        maxChars: Int = 40_000
    ) async throws -> DocumentReadResult {
        let path = expandPath(rawPath)
        guard !ProtectedHostShell.overlapsTelegram(URL(fileURLWithPath: path)) else { throw DocumentOfficePluginError.fileNotFound(path) }
        guard FileManager.default.fileExists(atPath: path) else {
            throw DocumentOfficePluginError.fileNotFound(path)
        }
        guard let format = DocumentFormat.detect(fromPath: path) else {
            throw DocumentOfficePluginError.unsupportedFormat(URL(fileURLWithPath: path).pathExtension)
        }

        let clampedMax = min(max(maxChars, 1_000), 200_000)

        switch format {
        case .pdf:
            guard let pdf = PDFDocument(url: URL(fileURLWithPath: path)) else {
                throw DocumentOfficePluginError.pdfLoadFailed(path)
            }
            let totalPages = pdf.pageCount
            let indices: [Int]
            if let pageRange, !pageRange.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                indices = try parsePageRange(pageRange, totalPages: totalPages)
            } else {
                indices = Array(0..<totalPages)
            }

            var chunks: [String] = []
            for idx in indices {
                let pageText = pdf.page(at: idx)?.string?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                chunks.append("--- Page \(idx + 1) of \(totalPages) ---\n\(pageText.isEmpty ? "(No extractable text on this page)" : pageText)")
            }
            let full = chunks.joined(separator: "\n\n")
            let truncated = full.count > clampedMax
            let output = truncated ? String(full.prefix(clampedMax)) : full
            return DocumentReadResult(
                filePath: path,
                format: .pdf,
                pageCount: totalPages,
                extractedText: output,
                truncated: truncated,
                totalCharacters: full.count,
                engineUsed: "PDFKit (native)"
            )

        case .docx:
            let env = inspectEnvironment()
            if env.venvInstalled && env.pythonDocxInstalled {
                if let extracted = try? await readDocxWithPython(path: path) {
                    let truncated = extracted.count > clampedMax
                    let output = truncated ? String(extracted.prefix(clampedMax)) : extracted
                    return DocumentReadResult(
                        filePath: path,
                        format: .docx,
                        extractedText: output,
                        truncated: truncated,
                        totalCharacters: extracted.count,
                        engineUsed: "python-docx"
                    )
                }
            }
            let text = try await readWithTextutil(path: path)
            let truncated = text.count > clampedMax
            let output = truncated ? String(text.prefix(clampedMax)) : text
            return DocumentReadResult(
                filePath: path,
                format: .docx,
                extractedText: output,
                truncated: truncated,
                totalCharacters: text.count,
                engineUsed: "textutil (native macOS)"
            )

        case .doc, .rtf, .odt, .html:
            let text = try await readWithTextutil(path: path)
            let truncated = text.count > clampedMax
            let output = truncated ? String(text.prefix(clampedMax)) : text
            return DocumentReadResult(
                filePath: path,
                format: format,
                extractedText: output,
                truncated: truncated,
                totalCharacters: text.count,
                engineUsed: "textutil (native macOS)"
            )

        case .txt, .markdown, .csv:
            let text = try String(contentsOfFile: path, encoding: .utf8)
            let truncated = text.count > clampedMax
            let output = truncated ? String(text.prefix(clampedMax)) : text
            return DocumentReadResult(
                filePath: path,
                format: format,
                extractedText: output,
                truncated: truncated,
                totalCharacters: text.count,
                engineUsed: "Foundation UTF-8"
            )

        case .xlsx:
            let env = inspectEnvironment()
            let (text, engine): (String, String)
            if env.venvInstalled && env.openpyxlInstalled,
               let pyText = try? await readXlsxWithPython(path: path) {
                text = pyText
                engine = "openpyxl"
            } else {
                text = try await readXlsxNatively(path: path)
                engine = "native OOXML"
            }
            let truncated = text.count > clampedMax
            let output = truncated ? String(text.prefix(clampedMax)) : text
            return DocumentReadResult(
                filePath: path,
                format: .xlsx,
                extractedText: output,
                truncated: truncated,
                totalCharacters: text.count,
                engineUsed: engine
            )

        case .pptx:
            let env = inspectEnvironment()
            let (text, engine): (String, String)
            if env.venvInstalled && env.pythonPptxInstalled,
               let pyText = try? await readPptxWithPython(path: path) {
                text = pyText
                engine = "python-pptx"
            } else {
                text = try await readPptxNatively(path: path)
                engine = "native OOXML"
            }
            let truncated = text.count > clampedMax
            let output = truncated ? String(text.prefix(clampedMax)) : text
            return DocumentReadResult(
                filePath: path,
                format: .pptx,
                extractedText: output,
                truncated: truncated,
                totalCharacters: text.count,
                engineUsed: engine
            )
        }
    }

    // MARK: - Search Inside Document

    public func searchDocument(
        at rawPath: String,
        query: String,
        maxMatches: Int = 25
    ) async throws -> [DocumentSearchMatch] {
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !needle.isEmpty else {
            throw DocumentOfficePluginError.invalidQuery("Search query cannot be empty.")
        }
        let path = expandPath(rawPath)
        guard !ProtectedHostShell.overlapsTelegram(URL(fileURLWithPath: path)) else { throw DocumentOfficePluginError.fileNotFound(path) }
        guard FileManager.default.fileExists(atPath: path) else {
            throw DocumentOfficePluginError.fileNotFound(path)
        }
        let format = DocumentFormat.detect(fromPath: path)

        if format == .pdf {
            guard let pdf = PDFDocument(url: URL(fileURLWithPath: path)) else {
                throw DocumentOfficePluginError.pdfLoadFailed(path)
            }
            var matches: [DocumentSearchMatch] = []
            for idx in 0..<pdf.pageCount {
                guard let pageText = pdf.page(at: idx)?.string, !pageText.isEmpty else { continue }
                let snippets = findSnippets(in: pageText, query: needle, limit: maxMatches - matches.count)
                for snippet in snippets {
                    matches.append(DocumentSearchMatch(pageOrSection: "Page \(idx + 1)", snippet: snippet))
                    if matches.count >= maxMatches { return matches }
                }
            }
            return matches
        }

        let read = try await readDocument(at: path, maxChars: 200_000)
        let snippets = findSnippets(in: read.extractedText, query: needle, limit: maxMatches)
        return snippets.enumerated().map { idx, snippet in
            DocumentSearchMatch(pageOrSection: "Match \(idx + 1)", snippet: snippet)
        }
    }

    // MARK: - Create PDF (Native CoreText + CoreGraphics, Zero Dependencies)

    public func createPDF(
        content: String,
        title: String? = nil,
        author: String? = nil,
        outputPath rawOutputPath: String?,
        pageSize: DocumentPageSize = .a4,
        config: DocumentOfficePluginConfig
    ) throws -> DocumentOperationResult {
        guard config.enabled else { throw DocumentOfficePluginError.pluginDisabled }
        guard config.allowDocumentCreationAndEditing else { throw DocumentOfficePluginError.creationDisabled }

        let destination = try resolveOutputPath(
            rawOutputPath: rawOutputPath,
            defaultDir: config.outputDirectoryPath,
            suggestedStem: nonEmpty(title) ?? "Document",
            ext: "pdf"
        )

        let attributed = Self.buildAttributedDocument(markdown: content, title: nonEmpty(title))
        let pageCount = try Self.renderAttributedStringToPDF(
            attributed,
            destinationURL: URL(fileURLWithPath: destination),
            pageSize: pageSize,
            title: nonEmpty(title),
            author: nonEmpty(author)
        )

        let sizeStr = formattedFileSize(atPath: destination)
        return DocumentOperationResult(
            action: "create_pdf",
            outputPaths: [destination],
            summary: "Created PDF (\(pageCount) page\(pageCount == 1 ? "" : "s"), \(pageSize.rawValue.uppercased()), \(sizeStr)) at \(destination).",
            engineUsed: "CoreText/CoreGraphics (native)"
        )
    }

    // MARK: - PDF Manipulation (Merge, Split, Rotate, Render Pages)

    public func mergePDFs(
        inputPaths rawPaths: [String],
        outputPath rawOutputPath: String?,
        config: DocumentOfficePluginConfig
    ) throws -> DocumentOperationResult {
        guard config.enabled else { throw DocumentOfficePluginError.pluginDisabled }
        guard config.allowDocumentCreationAndEditing else { throw DocumentOfficePluginError.creationDisabled }
        guard rawPaths.count >= 2 else {
            throw DocumentOfficePluginError.invalidQuery("merge_pdf requires at least 2 input PDF files.")
        }

        let destination = try resolveOutputPath(
            rawOutputPath: rawOutputPath,
            defaultDir: config.outputDirectoryPath,
            suggestedStem: "Merged-PDF",
            ext: "pdf"
        )

        let merged = PDFDocument()
        var insertedPages = 0
        for raw in rawPaths {
            let path = expandPath(raw)
            guard !ProtectedHostShell.overlapsTelegram(URL(fileURLWithPath: path)) else { throw DocumentOfficePluginError.fileNotFound(path) }
            guard FileManager.default.fileExists(atPath: path) else {
                throw DocumentOfficePluginError.fileNotFound(path)
            }
            guard let doc = PDFDocument(url: URL(fileURLWithPath: path)) else {
                throw DocumentOfficePluginError.pdfLoadFailed(path)
            }
            for i in 0..<doc.pageCount {
                if let page = doc.page(at: i) {
                    merged.insert(page, at: insertedPages)
                    insertedPages += 1
                }
            }
        }

        guard merged.write(to: URL(fileURLWithPath: destination)) else {
            throw DocumentOfficePluginError.operationFailed("Failed to write merged PDF to \(destination).")
        }

        return DocumentOperationResult(
            action: "merge_pdf",
            outputPaths: [destination],
            summary: "Merged \(rawPaths.count) PDFs (\(insertedPages) total pages, \(formattedFileSize(atPath: destination))) into \(destination).",
            engineUsed: "PDFKit (native)"
        )
    }

    public func splitPDF(
        inputPath rawPath: String,
        pageRange: String,
        outputPath rawOutputPath: String?,
        config: DocumentOfficePluginConfig
    ) throws -> DocumentOperationResult {
        guard config.enabled else { throw DocumentOfficePluginError.pluginDisabled }
        guard config.allowDocumentCreationAndEditing else { throw DocumentOfficePluginError.creationDisabled }

        let path = expandPath(rawPath)
        guard !ProtectedHostShell.overlapsTelegram(URL(fileURLWithPath: path)) else { throw DocumentOfficePluginError.fileNotFound(path) }
        guard FileManager.default.fileExists(atPath: path) else {
            throw DocumentOfficePluginError.fileNotFound(path)
        }
        guard let source = PDFDocument(url: URL(fileURLWithPath: path)) else {
            throw DocumentOfficePluginError.pdfLoadFailed(path)
        }

        let indices = try parsePageRange(pageRange, totalPages: source.pageCount)
        let stem = URL(fileURLWithPath: path).deletingPathExtension().lastPathComponent + "-pages"
        let destination = try resolveOutputPath(
            rawOutputPath: rawOutputPath,
            defaultDir: config.outputDirectoryPath,
            suggestedStem: stem,
            ext: "pdf"
        )

        let extracted = PDFDocument()
        for (outIndex, srcIndex) in indices.enumerated() {
            if let page = source.page(at: srcIndex) {
                extracted.insert(page, at: outIndex)
            }
        }

        guard extracted.write(to: URL(fileURLWithPath: destination)) else {
            throw DocumentOfficePluginError.operationFailed("Failed to write split PDF to \(destination).")
        }

        return DocumentOperationResult(
            action: "split_pdf",
            outputPaths: [destination],
            summary: "Extracted \(indices.count) page\(indices.count == 1 ? "" : "s") (\(pageRange)) to \(destination) (\(formattedFileSize(atPath: destination))).",
            engineUsed: "PDFKit (native)"
        )
    }

    public func rotatePDF(
        inputPath rawPath: String,
        degrees: Int,
        pageRange: String? = nil,
        outputPath rawOutputPath: String?,
        config: DocumentOfficePluginConfig
    ) throws -> DocumentOperationResult {
        guard config.enabled else { throw DocumentOfficePluginError.pluginDisabled }
        guard config.allowDocumentCreationAndEditing else { throw DocumentOfficePluginError.creationDisabled }
        guard [90, 180, 270, -90, -180, -270].contains(degrees) else {
            throw DocumentOfficePluginError.invalidQuery("rotation must be 90, 180, or 270 degrees.")
        }

        let path = expandPath(rawPath)
        guard !ProtectedHostShell.overlapsTelegram(URL(fileURLWithPath: path)) else { throw DocumentOfficePluginError.fileNotFound(path) }
        guard FileManager.default.fileExists(atPath: path) else {
            throw DocumentOfficePluginError.fileNotFound(path)
        }
        guard let doc = PDFDocument(url: URL(fileURLWithPath: path)) else {
            throw DocumentOfficePluginError.pdfLoadFailed(path)
        }

        let indices: [Int]
        if let pageRange, !pageRange.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            indices = try parsePageRange(pageRange, totalPages: doc.pageCount)
        } else {
            indices = Array(0..<doc.pageCount)
        }

        for idx in indices {
            if let page = doc.page(at: idx) {
                let normalized = ((page.rotation + degrees) % 360 + 360) % 360
                page.rotation = normalized
            }
        }

        let stem = URL(fileURLWithPath: path).deletingPathExtension().lastPathComponent + "-rotated"
        let destination = try resolveOutputPath(
            rawOutputPath: rawOutputPath,
            defaultDir: config.outputDirectoryPath,
            suggestedStem: stem,
            ext: "pdf"
        )

        guard doc.write(to: URL(fileURLWithPath: destination)) else {
            throw DocumentOfficePluginError.operationFailed("Failed to write rotated PDF to \(destination).")
        }

        return DocumentOperationResult(
            action: "rotate_pdf",
            outputPaths: [destination],
            summary: "Rotated \(indices.count) page\(indices.count == 1 ? "" : "s") by \(degrees)° and saved to \(destination).",
            engineUsed: "PDFKit (native)"
        )
    }

    public func renderPDFPagesToPNG(
        inputPath rawPath: String,
        pageRange: String? = nil,
        outputDirectory rawOutDir: String? = nil,
        dpi: Double = 144,
        config: DocumentOfficePluginConfig
    ) throws -> DocumentOperationResult {
        guard config.enabled else { throw DocumentOfficePluginError.pluginDisabled }
        guard config.allowDocumentCreationAndEditing else { throw DocumentOfficePluginError.creationDisabled }

        let path = expandPath(rawPath)
        guard !ProtectedHostShell.overlapsTelegram(URL(fileURLWithPath: path)) else { throw DocumentOfficePluginError.fileNotFound(path) }
        guard FileManager.default.fileExists(atPath: path) else {
            throw DocumentOfficePluginError.fileNotFound(path)
        }
        guard let doc = PDFDocument(url: URL(fileURLWithPath: path)) else {
            throw DocumentOfficePluginError.pdfLoadFailed(path)
        }

        let indices: [Int]
        if let pageRange, !pageRange.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            indices = try parsePageRange(pageRange, totalPages: doc.pageCount)
        } else {
            indices = Array(0..<min(doc.pageCount, 5))
        }

        let stem = URL(fileURLWithPath: path).deletingPathExtension().lastPathComponent
        let outDirPath: String
        if let rawOutDir, !rawOutDir.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            outDirPath = expandPath(rawOutDir)
        } else {
            outDirPath = URL(fileURLWithPath: expandPath(config.outputDirectoryPath), isDirectory: true)
                .appendingPathComponent("\(stem)-pages", isDirectory: true)
                .path
        }
        try validateSafeOutputPath(outDirPath)
        try FileManager.default.createDirectory(atPath: outDirPath, withIntermediateDirectories: true)

        let scale = max(1.0, min(dpi / 72.0, 3.0))
        var produced: [String] = []

        for idx in indices {
            guard let page = doc.page(at: idx) else { continue }
            let box = page.bounds(for: .mediaBox)
            let width = max(1, Int((box.width * scale).rounded()))
            let height = max(1, Int((box.height * scale).rounded()))

            guard let colorSpace = CGColorSpace(name: CGColorSpace.sRGB),
                  let ctx = CGContext(
                    data: nil,
                    width: width,
                    height: height,
                    bitsPerComponent: 8,
                    bytesPerRow: 0,
                    space: colorSpace,
                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
                  ) else {
                continue
            }

            ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
            ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
            ctx.scaleBy(x: scale, y: scale)
            page.draw(with: .mediaBox, to: ctx)

            if let cgImage = ctx.makeImage() {
                let rep = NSBitmapImageRep(cgImage: cgImage)
                if let pngData = rep.representation(using: .png, properties: [:]) {
                    let outFile = URL(fileURLWithPath: outDirPath, isDirectory: true)
                        .appendingPathComponent("\(stem)-page-\(idx + 1).png")
                    try pngData.write(to: outFile, options: .atomic)
                    produced.append(outFile.path)
                }
            }
        }

        return DocumentOperationResult(
            action: "render_pages",
            outputPaths: produced,
            summary: "Rendered \(produced.count) PDF page\(produced.count == 1 ? "" : "s") to PNG in \(outDirPath).",
            engineUsed: "PDFKit + CoreGraphics (native)"
        )
    }

    // MARK: - Create & Edit Word (.docx)

    public func createDocx(
        content: String,
        title: String? = nil,
        author: String? = nil,
        outputPath rawOutputPath: String?,
        config: DocumentOfficePluginConfig
    ) async throws -> DocumentOperationResult {
        guard config.enabled else { throw DocumentOfficePluginError.pluginDisabled }
        guard config.allowDocumentCreationAndEditing else { throw DocumentOfficePluginError.creationDisabled }

        let destination = try resolveOutputPath(
            rawOutputPath: rawOutputPath,
            defaultDir: config.outputDirectoryPath,
            suggestedStem: nonEmpty(title) ?? "Document",
            ext: "docx"
        )

        let env = inspectEnvironment()
        if env.venvInstalled && env.pythonDocxInstalled {
            do {
                try await createDocxWithPython(
                    markdown: content,
                    title: nonEmpty(title),
                    author: nonEmpty(author),
                    outputPath: destination
                )
                return DocumentOperationResult(
                    action: "create_docx",
                    outputPaths: [destination],
                    summary: "Created Word document (.docx, \(formattedFileSize(atPath: destination))) at \(destination).",
                    engineUsed: "python-docx"
                )
            } catch {
                // Fall back cleanly to native macOS textutil HTML -> DOCX pipeline
            }
        }

        let html = Self.markdownToHTMLDocument(markdown: content, title: nonEmpty(title))
        let tmpHTML = FileManager.default.temporaryDirectory
            .appendingPathComponent("openbot-docx-\(UUID().uuidString.prefix(8)).html")
        try html.write(to: tmpHTML, atomically: true, encoding: .utf8)
        defer { try? FileManager.default.removeItem(at: tmpHTML) }

        guard let textutil = env.textutilPath else {
            throw DocumentOfficePluginError.missingTool("textutil")
        }
        _ = try await runProcess(
            executable: textutil,
            arguments: ["-convert", "docx", "-inputencoding", "UTF-8", tmpHTML.path, "-output", destination]
        )

        return DocumentOperationResult(
            action: "create_docx",
            outputPaths: [destination],
            summary: "Created Word document (.docx, \(formattedFileSize(atPath: destination))) at \(destination).",
            engineUsed: "textutil (native macOS)"
        )
    }

    public func editDocx(
        inputPath rawPath: String,
        outputPath rawOutputPath: String? = nil,
        appendText: String? = nil,
        findText: String? = nil,
        replaceText: String? = nil,
        config: DocumentOfficePluginConfig
    ) async throws -> DocumentOperationResult {
        guard config.enabled else { throw DocumentOfficePluginError.pluginDisabled }
        guard config.allowDocumentCreationAndEditing else { throw DocumentOfficePluginError.creationDisabled }

        let path = expandPath(rawPath)
        guard !ProtectedHostShell.overlapsTelegram(URL(fileURLWithPath: path)) else { throw DocumentOfficePluginError.fileNotFound(path) }
        guard FileManager.default.fileExists(atPath: path) else {
            throw DocumentOfficePluginError.fileNotFound(path)
        }
        guard DocumentFormat.detect(fromPath: path) == .docx else {
            throw DocumentOfficePluginError.unsupportedFormat("edit_docx requires a .docx file.")
        }
        let hasAppend = nonEmpty(appendText) != nil
        let hasReplace = nonEmpty(findText) != nil
        guard hasAppend || hasReplace else {
            throw DocumentOfficePluginError.invalidQuery("edit_docx requires 'append_text' and/or 'find_text' + 'replace_text'.")
        }

        let destination: String
        if let rawOutputPath, !rawOutputPath.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            destination = expandPath(rawOutputPath)
            try validateSafeOutputPath(destination)
            try FileManager.default.createDirectory(
                atPath: URL(fileURLWithPath: destination).deletingLastPathComponent().path,
                withIntermediateDirectories: true
            )
        } else {
            try validateSafeOutputPath(path)
            destination = path
        }

        let env = inspectEnvironment()
        if env.venvInstalled && env.pythonDocxInstalled {
            let replacementsCount = try await editDocxWithPython(
                inputPath: path,
                outputPath: destination,
                appendText: nonEmpty(appendText),
                findText: nonEmpty(findText),
                replaceText: replaceText ?? ""
            )
            var ops: [String] = []
            if hasReplace { ops.append("replaced \(replacementsCount) occurrence\(replacementsCount == 1 ? "" : "s")") }
            if hasAppend { ops.append("appended new content") }
            return DocumentOperationResult(
                action: "edit_docx",
                outputPaths: [destination],
                summary: "Updated Word document (\(ops.joined(separator: ", "))) at \(destination).",
                engineUsed: "python-docx"
            )
        }

        // Native macOS fallback via textutil HTML round-trip
        guard let textutil = env.textutilPath else {
            throw DocumentOfficePluginError.missingTool("textutil")
        }
        var html = try await runProcess(
            executable: textutil,
            arguments: ["-convert", "html", "-stdout", path]
        )

        var ops: [String] = []
        if let needle = nonEmpty(findText) {
            let escapedNeedle = Self.escapeHTML(needle)
            let escapedReplacement = Self.escapeHTML(replaceText ?? "")
            let before = html
            html = html.replacingOccurrences(of: escapedNeedle, with: escapedReplacement)
            if html == before && escapedNeedle != needle {
                html = html.replacingOccurrences(of: needle, with: escapedReplacement)
            }
            ops.append("applied find/replace")
        }
        if let extra = nonEmpty(appendText) {
            let extraHTML = Self.markdownBodyToHTML(extra)
            if let range = html.range(of: "</body>", options: [.caseInsensitive, .backwards]) {
                html.insert(contentsOf: "\n\(extraHTML)\n", at: range.lowerBound)
            } else {
                html += "\n\(extraHTML)"
            }
            ops.append("appended new content")
        }

        let tmpHTML = FileManager.default.temporaryDirectory
            .appendingPathComponent("openbot-edit-docx-\(UUID().uuidString.prefix(8)).html")
        try html.write(to: tmpHTML, atomically: true, encoding: .utf8)
        defer { try? FileManager.default.removeItem(at: tmpHTML) }

        _ = try await runProcess(
            executable: textutil,
            arguments: ["-convert", "docx", "-inputencoding", "UTF-8", tmpHTML.path, "-output", destination]
        )

        return DocumentOperationResult(
            action: "edit_docx",
            outputPaths: [destination],
            summary: "Updated Word document (\(ops.joined(separator: ", "))) at \(destination).",
            engineUsed: "textutil (native macOS)"
        )
    }

    // MARK: - Convert Between Formats

    public func convertDocument(
        inputPath rawPath: String,
        targetFormat: DocumentFormat,
        outputPath rawOutputPath: String? = nil,
        config: DocumentOfficePluginConfig
    ) async throws -> DocumentOperationResult {
        guard config.enabled else { throw DocumentOfficePluginError.pluginDisabled }
        guard config.allowFormatConversion else { throw DocumentOfficePluginError.conversionDisabled }

        let path = expandPath(rawPath)
        guard !ProtectedHostShell.overlapsTelegram(URL(fileURLWithPath: path)) else { throw DocumentOfficePluginError.fileNotFound(path) }
        guard FileManager.default.fileExists(atPath: path) else {
            throw DocumentOfficePluginError.fileNotFound(path)
        }
        guard let sourceFormat = DocumentFormat.detect(fromPath: path) else {
            throw DocumentOfficePluginError.unsupportedFormat(URL(fileURLWithPath: path).pathExtension)
        }

        let stem = URL(fileURLWithPath: path).deletingPathExtension().lastPathComponent
        let destination = try resolveOutputPath(
            rawOutputPath: rawOutputPath,
            defaultDir: config.outputDirectoryPath,
            suggestedStem: stem,
            ext: targetFormat.rawValue
        )

        let env = inspectEnvironment()

        // 1. Target is PDF
        if targetFormat == .pdf {
            if sourceFormat == .pdf {
                try FileManager.default.copyItem(atPath: path, toPath: destination)
                return DocumentOperationResult(
                    action: "convert",
                    outputPaths: [destination],
                    summary: "Copied PDF to \(destination).",
                    engineUsed: "FileManager"
                )
            }
            // Prefer LibreOffice headless if installed for pixel-accurate Office -> PDF conversion
            if let soffice = env.sofficePath, [.docx, .doc, .rtf, .odt, .xlsx, .pptx].contains(sourceFormat) {
                let outDir = URL(fileURLWithPath: destination).deletingLastPathComponent()
                _ = try await runProcess(
                    executable: soffice,
                    arguments: ["--headless", "--convert-to", "pdf", "--outdir", outDir.path, path]
                )
                let expected = outDir.appendingPathComponent("\(stem).pdf").path
                if FileManager.default.fileExists(atPath: expected) {
                    if expected != destination {
                        try? FileManager.default.removeItem(atPath: destination)
                        try FileManager.default.moveItem(atPath: expected, toPath: destination)
                    }
                    return DocumentOperationResult(
                        action: "convert",
                        outputPaths: [destination],
                        summary: "Converted \(sourceFormat.rawValue.uppercased()) to PDF at \(destination) (\(formattedFileSize(atPath: destination))).",
                        engineUsed: "LibreOffice (soffice)"
                    )
                }
            }

            // Native macOS conversion: read text/markdown and render to PDF via CoreText
            let read = try await readDocument(at: path, maxChars: 200_000)
            let created = try createPDF(
                content: read.extractedText,
                title: stem,
                outputPath: destination,
                pageSize: config.defaultPageSize,
                config: config
            )
            return DocumentOperationResult(
                action: "convert",
                outputPaths: created.outputPaths,
                summary: "Converted \(sourceFormat.rawValue.uppercased()) to PDF at \(destination) (\(formattedFileSize(atPath: destination))).",
                engineUsed: created.engineUsed
            )
        }

        // 2. Source is PDF -> TXT / MD / DOCX / RTF / HTML
        if sourceFormat == .pdf {
            let read = try await readDocument(at: path, maxChars: 200_000)
            switch targetFormat {
            case .txt, .markdown:
                try read.extractedText.write(toFile: destination, atomically: true, encoding: .utf8)
                return DocumentOperationResult(
                    action: "convert",
                    outputPaths: [destination],
                    summary: "Converted PDF to \(targetFormat.rawValue.uppercased()) at \(destination) (\(formattedFileSize(atPath: destination))).",
                    engineUsed: "PDFKit (native)"
                )
            case .docx:
                let created = try await createDocx(
                    content: read.extractedText,
                    title: stem,
                    outputPath: destination,
                    config: config
                )
                return DocumentOperationResult(
                    action: "convert",
                    outputPaths: created.outputPaths,
                    summary: "Converted PDF to Word (.docx) at \(destination) (\(formattedFileSize(atPath: destination))).",
                    engineUsed: "PDFKit + \(created.engineUsed)"
                )
            case .html, .rtf, .odt:
                guard let textutil = env.textutilPath else {
                    throw DocumentOfficePluginError.missingTool("textutil")
                }
                let tmpTxt = FileManager.default.temporaryDirectory
                    .appendingPathComponent("openbot-pdfconv-\(UUID().uuidString.prefix(8)).txt")
                try read.extractedText.write(to: tmpTxt, atomically: true, encoding: .utf8)
                defer { try? FileManager.default.removeItem(at: tmpTxt) }
                _ = try await runProcess(
                    executable: textutil,
                    arguments: ["-convert", targetFormat.rawValue, "-inputencoding", "UTF-8", tmpTxt.path, "-output", destination]
                )
                return DocumentOperationResult(
                    action: "convert",
                    outputPaths: [destination],
                    summary: "Converted PDF to \(targetFormat.rawValue.uppercased()) at \(destination) (\(formattedFileSize(atPath: destination))).",
                    engineUsed: "PDFKit + textutil"
                )
            default:
                throw DocumentOfficePluginError.unsupportedFormat("PDF -> \(targetFormat.rawValue)")
            }
        }

        // 3. Markdown -> DOCX / RTF / HTML / ODT / TXT
        if sourceFormat == .markdown {
            let md = try String(contentsOfFile: path, encoding: .utf8)
            if targetFormat == .docx {
                let created = try await createDocx(content: md, title: stem, outputPath: destination, config: config)
                return DocumentOperationResult(
                    action: "convert",
                    outputPaths: created.outputPaths,
                    summary: "Converted Markdown to Word (.docx) at \(destination) (\(formattedFileSize(atPath: destination))).",
                    engineUsed: created.engineUsed
                )
            }
            if targetFormat == .txt {
                try md.write(toFile: destination, atomically: true, encoding: .utf8)
                return DocumentOperationResult(
                    action: "convert",
                    outputPaths: [destination],
                    summary: "Converted Markdown to TXT at \(destination).",
                    engineUsed: "Foundation UTF-8"
                )
            }
            let html = Self.markdownToHTMLDocument(markdown: md, title: stem)
            if targetFormat == .html {
                try html.write(toFile: destination, atomically: true, encoding: .utf8)
                return DocumentOperationResult(
                    action: "convert",
                    outputPaths: [destination],
                    summary: "Converted Markdown to HTML at \(destination).",
                    engineUsed: "native Markdown renderer"
                )
            }
            if [.rtf, .odt].contains(targetFormat), let textutil = env.textutilPath {
                let tmpHTML = FileManager.default.temporaryDirectory
                    .appendingPathComponent("openbot-mdconv-\(UUID().uuidString.prefix(8)).html")
                try html.write(to: tmpHTML, atomically: true, encoding: .utf8)
                defer { try? FileManager.default.removeItem(at: tmpHTML) }
                _ = try await runProcess(
                    executable: textutil,
                    arguments: ["-convert", targetFormat.rawValue, "-inputencoding", "UTF-8", tmpHTML.path, "-output", destination]
                )
                return DocumentOperationResult(
                    action: "convert",
                    outputPaths: [destination],
                    summary: "Converted Markdown to \(targetFormat.rawValue.uppercased()) at \(destination).",
                    engineUsed: "textutil (native macOS)"
                )
            }
        }

        // 4. Direct textutil conversion (DOCX, DOC, RTF, ODT, HTML, TXT)
        let textutilSupported: Set<DocumentFormat> = [.docx, .doc, .rtf, .odt, .html, .txt]
        if textutilSupported.contains(sourceFormat) && textutilSupported.contains(targetFormat),
           targetFormat != .doc {
            guard let textutil = env.textutilPath else {
                throw DocumentOfficePluginError.missingTool("textutil")
            }
            _ = try await runProcess(
                executable: textutil,
                arguments: ["-convert", targetFormat.rawValue, path, "-output", destination]
            )
            return DocumentOperationResult(
                action: "convert",
                outputPaths: [destination],
                summary: "Converted \(sourceFormat.rawValue.uppercased()) to \(targetFormat.rawValue.uppercased()) at \(destination) (\(formattedFileSize(atPath: destination))).",
                engineUsed: "textutil (native macOS)"
            )
        }

        if targetFormat == .markdown || targetFormat == .txt {
            let read = try await readDocument(at: path, maxChars: 200_000)
            try read.extractedText.write(toFile: destination, atomically: true, encoding: .utf8)
            return DocumentOperationResult(
                action: "convert",
                outputPaths: [destination],
                summary: "Extracted \(sourceFormat.rawValue.uppercased()) to \(targetFormat.rawValue.uppercased()) at \(destination).",
                engineUsed: read.engineUsed
            )
        }

        throw DocumentOfficePluginError.unsupportedFormat("\(sourceFormat.rawValue) -> \(targetFormat.rawValue)")
    }

    // MARK: - Agent [[DOC_QUERY]] Parsing & Execution

    public func executeAgentQuery(
        _ rawPayload: String,
        config: DocumentOfficePluginConfig
    ) async -> String {
        guard config.enabled else {
            return "ERROR: \(DocumentOfficePluginError.pluginDisabled.localizedDescription)"
        }

        let trimmed = rawPayload.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return "ERROR: Empty doc_query payload."
        }

        guard let data = trimmed.data(using: .utf8),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return "ERROR: doc_query payload must be valid JSON."
        }

        let action = (json["action"] as? String ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()

        do {
            switch action {
            case "inspect", "info":
                guard let filePath = nonEmpty(json["file_path"] as? String ?? json["path"] as? String) else {
                    throw DocumentOfficePluginError.invalidQuery("Missing 'file_path' for '\(action)'.")
                }
                let meta = try await inspectDocument(at: filePath)
                return formatMetadata(meta)

            case "read", "extract":
                guard let filePath = nonEmpty(json["file_path"] as? String ?? json["path"] as? String) else {
                    throw DocumentOfficePluginError.invalidQuery("Missing 'file_path' for '\(action)'.")
                }
                let pageRange = nonEmpty(json["page_range"] as? String)
                let maxChars = (json["max_chars"] as? Int) ?? config.maxExtractCharacters
                let res = try await readDocument(at: filePath, pageRange: pageRange, maxChars: maxChars)
                return formatReadResult(res)

            case "search":
                guard let filePath = nonEmpty(json["file_path"] as? String ?? json["path"] as? String) else {
                    throw DocumentOfficePluginError.invalidQuery("Missing 'file_path' for 'search'.")
                }
                guard let query = nonEmpty(json["query"] as? String) else {
                    throw DocumentOfficePluginError.invalidQuery("Missing 'query' for 'search'.")
                }
                let matches = try await searchDocument(at: filePath, query: query)
                return formatSearchMatches(matches, filePath: expandPath(filePath), query: query)

            case "create_pdf":
                guard let content = nonEmpty(json["content"] as? String ?? json["markdown"] as? String ?? json["text"] as? String) else {
                    throw DocumentOfficePluginError.invalidQuery("Missing 'content' for 'create_pdf'.")
                }
                let title = nonEmpty(json["title"] as? String)
                let author = nonEmpty(json["author"] as? String)
                let outputPath = nonEmpty(json["output_path"] as? String)
                let pageSize = DocumentPageSize.parse(json["page_size"] as? String) ?? config.defaultPageSize
                let res = try createPDF(
                    content: content,
                    title: title,
                    author: author,
                    outputPath: outputPath,
                    pageSize: pageSize,
                    config: config
                )
                return formatOperationResult(res)

            case "create_docx":
                guard let content = nonEmpty(json["content"] as? String ?? json["markdown"] as? String ?? json["text"] as? String) else {
                    throw DocumentOfficePluginError.invalidQuery("Missing 'content' for 'create_docx'.")
                }
                let title = nonEmpty(json["title"] as? String)
                let author = nonEmpty(json["author"] as? String)
                let outputPath = nonEmpty(json["output_path"] as? String)
                let res = try await createDocx(
                    content: content,
                    title: title,
                    author: author,
                    outputPath: outputPath,
                    config: config
                )
                return formatOperationResult(res)

            case "edit_docx":
                guard let filePath = nonEmpty(json["file_path"] as? String ?? json["path"] as? String) else {
                    throw DocumentOfficePluginError.invalidQuery("Missing 'file_path' for 'edit_docx'.")
                }
                let res = try await editDocx(
                    inputPath: filePath,
                    outputPath: nonEmpty(json["output_path"] as? String),
                    appendText: nonEmpty(json["append_text"] as? String),
                    findText: nonEmpty(json["find_text"] as? String),
                    replaceText: json["replace_text"] as? String,
                    config: config
                )
                return formatOperationResult(res)

            case "convert":
                guard let filePath = nonEmpty(json["file_path"] as? String ?? json["path"] as? String) else {
                    throw DocumentOfficePluginError.invalidQuery("Missing 'file_path' for 'convert'.")
                }
                guard let rawTarget = nonEmpty(json["target_format"] as? String),
                      let targetFormat = DocumentFormat.parse(rawTarget) else {
                    throw DocumentOfficePluginError.invalidQuery("Missing or invalid 'target_format' for 'convert' (pdf, docx, rtf, html, md, txt, odt).")
                }
                let res = try await convertDocument(
                    inputPath: filePath,
                    targetFormat: targetFormat,
                    outputPath: nonEmpty(json["output_path"] as? String),
                    config: config
                )
                return formatOperationResult(res)

            case "merge_pdf":
                guard let inputPaths = json["input_paths"] as? [String], inputPaths.count >= 2 else {
                    throw DocumentOfficePluginError.invalidQuery("Missing 'input_paths' array (at least 2 PDF files) for 'merge_pdf'.")
                }
                let res = try mergePDFs(
                    inputPaths: inputPaths,
                    outputPath: nonEmpty(json["output_path"] as? String),
                    config: config
                )
                return formatOperationResult(res)

            case "split_pdf", "extract_pages":
                guard let filePath = nonEmpty(json["file_path"] as? String ?? json["path"] as? String) else {
                    throw DocumentOfficePluginError.invalidQuery("Missing 'file_path' for 'split_pdf'.")
                }
                guard let pageRange = nonEmpty(json["page_range"] as? String) else {
                    throw DocumentOfficePluginError.invalidQuery("Missing 'page_range' (e.g. '1-3' or '1,4-6') for 'split_pdf'.")
                }
                let res = try splitPDF(
                    inputPath: filePath,
                    pageRange: pageRange,
                    outputPath: nonEmpty(json["output_path"] as? String),
                    config: config
                )
                return formatOperationResult(res)

            case "rotate_pdf":
                guard let filePath = nonEmpty(json["file_path"] as? String ?? json["path"] as? String) else {
                    throw DocumentOfficePluginError.invalidQuery("Missing 'file_path' for 'rotate_pdf'.")
                }
                let degrees = (json["rotation"] as? Int) ?? 90
                let res = try rotatePDF(
                    inputPath: filePath,
                    degrees: degrees,
                    pageRange: nonEmpty(json["page_range"] as? String),
                    outputPath: nonEmpty(json["output_path"] as? String),
                    config: config
                )
                return formatOperationResult(res)

            case "render_pages":
                guard let filePath = nonEmpty(json["file_path"] as? String ?? json["path"] as? String) else {
                    throw DocumentOfficePluginError.invalidQuery("Missing 'file_path' for 'render_pages'.")
                }
                let res = try renderPDFPagesToPNG(
                    inputPath: filePath,
                    pageRange: nonEmpty(json["page_range"] as? String),
                    outputDirectory: nonEmpty(json["output_path"] as? String),
                    config: config
                )
                return formatOperationResult(res)

            default:
                return "ERROR: Unknown doc_query action '\(action)'. Supported actions: inspect, read, search, create_pdf, create_docx, edit_docx, convert, merge_pdf, split_pdf, rotate_pdf, render_pages."
            }
        } catch {
            return "ERROR: \(error.localizedDescription)"
        }
    }

    // MARK: - System Prompt Injection

    public static func buildPromptSection(
        config: DocumentOfficePluginConfig,
        env: DocumentEnvironmentStatus? = nil
    ) -> String {
        guard config.enabled else { return "" }
        let runtimeNote: String
        if let env {
            runtimeNote = env.summaryText
        } else {
            runtimeNote = "Native macOS PDFKit + textutil ready"
        }
        return """
        PDF & WORD OFFICE SUITE (`doc_query` / `[[DOC_QUERY]]`):
        - Status: Active (\(runtimeNote)). Default output folder: `\(config.outputDirectoryPath)`.
        - Creation/editing: \(config.allowDocumentCreationAndEditing ? "enabled" : "disabled") · Format conversion: \(config.allowFormatConversion ? "enabled" : "disabled").
        - Supported formats: PDF (`.pdf`), Word (`.docx`, `.doc`, `.rtf`, `.odt`), HTML/Markdown/TXT, plus Excel (`.xlsx`) and PowerPoint (`.pptx`) text extraction.
        - Use `doc_query` directly (zero confirmation friction) to inspect metadata, read/extract text (with optional `page_range`), search inside documents, create formatted PDFs (`create_pdf`) or Word files (`create_docx`) from Markdown, edit `.docx` (`edit_docx`), merge/split/rotate/render PDFs, and convert between formats (`convert`).
        - For advanced CLI document processing (`textutil`, `pdftotext`, `pdfinfo`, `qpdf`, `pandoc`, `soffice`), OpenBot's `document_office_tools` security preset pre-approves single clean commands without shell chaining.
        """
    }

    // MARK: - Formatting Helpers

    private func formatMetadata(_ meta: DocumentMetadata) -> String {
        var lines: [String] = [
            "File: \(meta.filePath)",
            "Format: \(meta.format.displayName)",
            "Size: \(ByteCountFormatter.string(fromByteCount: meta.fileSizeBytes, countStyle: .file))"
        ]
        if let pages = meta.pageCount { lines.append("Pages: \(pages)") }
        if let title = meta.title { lines.append("Title: \(title)") }
        if let author = meta.author { lines.append("Author: \(author)") }
        if let subject = meta.subject { lines.append("Subject: \(subject)") }
        if let creator = meta.creator { lines.append("Creator: \(creator)") }
        if meta.isEncrypted { lines.append("Encrypted: Yes") }
        if let words = meta.wordCountEstimate { lines.append("Estimated words: ~\(words)") }
        if !meta.outlineItems.isEmpty {
            lines.append("Table of contents:")
            for item in meta.outlineItems.prefix(20) {
                lines.append("  - \(item)")
            }
        }
        if !meta.extraNotes.isEmpty {
            lines.append("Additional info:\n\(meta.extraNotes.joined(separator: "\n"))")
        }
        return lines.joined(separator: "\n")
    }

    private func formatReadResult(_ result: DocumentReadResult) -> String {
        var header = "File: \(result.filePath) | Format: \(result.format.rawValue.uppercased()) | Engine: \(result.engineUsed)"
        if let pages = result.pageCount { header += " | Pages: \(pages)" }
        if result.truncated {
            header += " | Truncated: showing \(result.extractedText.count) of \(result.totalCharacters) chars (use page_range for specific pages)"
        }
        return "\(header)\n\n\(result.extractedText)"
    }

    private func formatSearchMatches(_ matches: [DocumentSearchMatch], filePath: String, query: String) -> String {
        guard !matches.isEmpty else {
            return "No matches found for \"\(query)\" in \(filePath)."
        }
        var lines: [String] = ["Found \(matches.count) match\(matches.count == 1 ? "" : "es") for \"\(query)\" in \(filePath):"]
        for match in matches {
            lines.append("- [\(match.pageOrSection)] \(match.snippet)")
        }
        return lines.joined(separator: "\n")
    }

    private func formatOperationResult(_ res: DocumentOperationResult) -> String {
        var lines = [
            res.summary,
            "Engine: \(res.engineUsed)"
        ]
        if res.outputPaths.count == 1, let single = res.outputPaths.first {
            lines.append("Output path: \(single)")
        } else if res.outputPaths.count > 1 {
            lines.append("Output files (\(res.outputPaths.count)):")
            for p in res.outputPaths {
                lines.append("  - \(p)")
            }
        }
        return lines.joined(separator: "\n")
    }

    // MARK: - Page Range & Path Validation

    public func parsePageRange(_ raw: String, totalPages: Int) throws -> [Int] {
        guard totalPages > 0 else {
            throw DocumentOfficePluginError.invalidPageRange(raw)
        }
        let cleaned = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else {
            throw DocumentOfficePluginError.invalidPageRange(raw)
        }

        var result: [Int] = []
        var seen = Set<Int>()
        for part in cleaned.split(separator: ",") {
            let token = part.trimmingCharacters(in: .whitespacesAndNewlines)
            if token.contains("-") {
                let bounds = token.split(separator: "-", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
                guard bounds.count == 2,
                      let start = Int(bounds[0]),
                      let end = Int(bounds[1]),
                      start >= 1, end >= start, end <= totalPages else {
                    throw DocumentOfficePluginError.invalidPageRange(raw)
                }
                for p in start...end {
                    let idx = p - 1
                    if seen.insert(idx).inserted {
                        result.append(idx)
                    }
                }
            } else {
                guard let page = Int(token), page >= 1, page <= totalPages else {
                    throw DocumentOfficePluginError.invalidPageRange(raw)
                }
                let idx = page - 1
                if seen.insert(idx).inserted {
                    result.append(idx)
                }
            }
        }

        guard !result.isEmpty else {
            throw DocumentOfficePluginError.invalidPageRange(raw)
        }
        return result
    }

    private func resolveOutputPath(
        rawOutputPath: String?,
        defaultDir: String,
        suggestedStem: String,
        ext: String
    ) throws -> String {
        let fm = FileManager.default
        let resolved: String
        if let rawOutputPath, !rawOutputPath.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            let expanded = expandPath(rawOutputPath)
            var isDir: ObjCBool = false
            if fm.fileExists(atPath: expanded, isDirectory: &isDir), isDir.boolValue {
                let safeStem = sanitizeFilename(suggestedStem)
                resolved = URL(fileURLWithPath: expanded, isDirectory: true)
                    .appendingPathComponent("\(safeStem).\(ext)")
                    .path
            } else if URL(fileURLWithPath: expanded).pathExtension.isEmpty {
                resolved = expanded + ".\(ext)"
            } else {
                resolved = expanded
            }
        } else {
            let baseDir = expandPath(defaultDir)
            let safeStem = sanitizeFilename(suggestedStem)
            let timestamp = Self.compactTimestamp()
            resolved = URL(fileURLWithPath: baseDir, isDirectory: true)
                .appendingPathComponent("\(safeStem)-\(timestamp).\(ext)")
                .path
        }

        try validateSafeOutputPath(resolved)
        let parentDir = URL(fileURLWithPath: resolved).deletingLastPathComponent().path
        try fm.createDirectory(atPath: parentDir, withIntermediateDirectories: true)
        return resolved
    }

    private func validateSafeOutputPath(_ path: String) throws {
        let standardized = URL(fileURLWithPath: path).standardizedFileURL.path
        let lower = standardized.lowercased()
        let blockedPrefixes = ["/system/", "/usr/", "/bin/", "/sbin/", "/private/etc/", "/etc/"]
        if ProtectedHostShell.overlapsTelegram(URL(fileURLWithPath: path)) || blockedPrefixes.contains(where: { lower.hasPrefix($0) }) || lower.contains("/.ssh/") {
            throw DocumentOfficePluginError.unsafeOutputPath(standardized)
        }
    }

    private func expandPath(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        return (trimmed as NSString).expandingTildeInPath
    }

    private func sanitizeFilename(_ raw: String) -> String {
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-_ "))
        let cleaned = raw.unicodeScalars.map { allowed.contains($0) ? Character($0) : "-" }
        let collapsed = String(cleaned)
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "  ", with: " ")
        let clipped = String(collapsed.prefix(64)).trimmingCharacters(in: CharacterSet(charactersIn: "- "))
        return clipped.isEmpty ? "Document" : clipped
    }

    private static func compactTimestamp() -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        formatter.locale = Locale(identifier: "en_US_POSIX")
        return formatter.string(from: Date())
    }

    private func nonEmpty(_ value: String?) -> String? {
        guard let trimmed = value?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else {
            return nil
        }
        return trimmed
    }

    private func formattedFileSize(atPath path: String) -> String {
        let attrs = (try? FileManager.default.attributesOfItem(atPath: path)) ?? [:]
        let bytes = (attrs[.size] as? NSNumber)?.int64Value ?? 0
        return ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }

    // MARK: - Native CoreText PDF Renderer

    private static func buildAttributedDocument(markdown: String, title: String?) -> NSAttributedString {
        let output = NSMutableAttributedString()

        let bodyFont = NSFont.systemFont(ofSize: 11, weight: .regular)
        let boldFont = NSFont.systemFont(ofSize: 11, weight: .semibold)
        let italicFont = NSFontManager.shared.convert(bodyFont, toHaveTrait: .italicFontMask)
        let codeFont = NSFont.monospacedSystemFont(ofSize: 9.5, weight: .regular)
        let h1Font = NSFont.systemFont(ofSize: 18, weight: .bold)
        let h2Font = NSFont.systemFont(ofSize: 14.5, weight: .bold)
        let h3Font = NSFont.systemFont(ofSize: 12.5, weight: .semibold)
        let titleFont = NSFont.systemFont(ofSize: 21, weight: .bold)

        let inkColor = NSColor(calibratedWhite: 0.10, alpha: 1.0)
        let mutedColor = NSColor(calibratedWhite: 0.35, alpha: 1.0)

        func paragraphStyle(spaceBefore: CGFloat = 0, spaceAfter: CGFloat = 6, lineSpacing: CGFloat = 3.5, headIndent: CGFloat = 0) -> NSParagraphStyle {
            let p = NSMutableParagraphStyle()
            p.paragraphSpacingBefore = spaceBefore
            p.paragraphSpacing = spaceAfter
            p.lineSpacing = lineSpacing
            p.headIndent = headIndent
            p.firstLineHeadIndent = headIndent
            return p
        }

        if let title, !title.isEmpty {
            output.append(NSAttributedString(string: "\(title)\n", attributes: [
                .font: titleFont,
                .foregroundColor: inkColor,
                .paragraphStyle: paragraphStyle(spaceBefore: 0, spaceAfter: 12, lineSpacing: 4)
            ]))
        }

        let lines = markdown.components(separatedBy: .newlines)
        var inCodeBlock = false

        for rawLine in lines {
            let trimmed = rawLine.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("```") {
                inCodeBlock.toggle()
                continue
            }

            if inCodeBlock {
                output.append(NSAttributedString(string: "\(rawLine)\n", attributes: [
                    .font: codeFont,
                    .foregroundColor: mutedColor,
                    .paragraphStyle: paragraphStyle(spaceBefore: 0, spaceAfter: 2, lineSpacing: 2, headIndent: 12)
                ]))
                continue
            }

            if trimmed.isEmpty {
                continue
            }

            if trimmed == "---" || trimmed == "***" || trimmed == "___" {
                output.append(NSAttributedString(string: "────────────────────────────────────────────────────────\n", attributes: [
                    .font: NSFont.systemFont(ofSize: 8),
                    .foregroundColor: NSColor(calibratedWhite: 0.72, alpha: 1.0),
                    .paragraphStyle: paragraphStyle(spaceBefore: 4, spaceAfter: 8)
                ]))
                continue
            }

            if trimmed.hasPrefix("### ") {
                let text = String(trimmed.dropFirst(4))
                output.append(NSAttributedString(string: "\(text)\n", attributes: [
                    .font: h3Font,
                    .foregroundColor: inkColor,
                    .paragraphStyle: paragraphStyle(spaceBefore: 10, spaceAfter: 4)
                ]))
            } else if trimmed.hasPrefix("## ") {
                let text = String(trimmed.dropFirst(3))
                output.append(NSAttributedString(string: "\(text)\n", attributes: [
                    .font: h2Font,
                    .foregroundColor: inkColor,
                    .paragraphStyle: paragraphStyle(spaceBefore: 12, spaceAfter: 5)
                ]))
            } else if trimmed.hasPrefix("# ") {
                let text = String(trimmed.dropFirst(2))
                output.append(NSAttributedString(string: "\(text)\n", attributes: [
                    .font: h1Font,
                    .foregroundColor: inkColor,
                    .paragraphStyle: paragraphStyle(spaceBefore: 14, spaceAfter: 6)
                ]))
            } else if trimmed.hasPrefix("- ") || trimmed.hasPrefix("* ") {
                let itemText = String(trimmed.dropFirst(2))
                let styled = renderInlineMarkdown(
                    "• \(itemText)\n",
                    baseFont: bodyFont,
                    boldFont: boldFont,
                    italicFont: italicFont,
                    codeFont: codeFont,
                    color: inkColor,
                    paragraphStyle: paragraphStyle(spaceBefore: 0, spaceAfter: 4, headIndent: 14)
                )
                output.append(styled)
            } else {
                let styled = renderInlineMarkdown(
                    "\(trimmed)\n",
                    baseFont: bodyFont,
                    boldFont: boldFont,
                    italicFont: italicFont,
                    codeFont: codeFont,
                    color: inkColor,
                    paragraphStyle: paragraphStyle(spaceBefore: 0, spaceAfter: 6)
                )
                output.append(styled)
            }
        }

        if output.length == 0 {
            output.append(NSAttributedString(string: " ", attributes: [.font: bodyFont, .foregroundColor: inkColor]))
        }
        return output
    }

    private static func renderInlineMarkdown(
        _ input: String,
        baseFont: NSFont,
        boldFont: NSFont,
        italicFont: NSFont,
        codeFont: NSFont,
        color: NSColor,
        paragraphStyle: NSParagraphStyle
    ) -> NSAttributedString {
        let result = NSMutableAttributedString()
        let baseAttrs: [NSAttributedString.Key: Any] = [
            .font: baseFont,
            .foregroundColor: color,
            .paragraphStyle: paragraphStyle
        ]
        var idx = input.startIndex
        while idx < input.endIndex {
            if input[idx...].hasPrefix("**"),
               let close = input.range(of: "**", range: input.index(idx, offsetBy: 2)..<input.endIndex) {
                let inner = String(input[input.index(idx, offsetBy: 2)..<close.lowerBound])
                var attrs = baseAttrs
                attrs[.font] = boldFont
                result.append(NSAttributedString(string: inner, attributes: attrs))
                idx = close.upperBound
            } else if input[idx] == "`",
                      let close = input[input.index(after: idx)...].firstIndex(of: "`") {
                let inner = String(input[input.index(after: idx)..<close])
                var attrs = baseAttrs
                attrs[.font] = codeFont
                result.append(NSAttributedString(string: inner, attributes: attrs))
                idx = input.index(after: close)
            } else if input[idx] == "*",
                      let close = input[input.index(after: idx)...].firstIndex(of: "*"),
                      close > input.index(after: idx) {
                let inner = String(input[input.index(after: idx)..<close])
                var attrs = baseAttrs
                attrs[.font] = italicFont
                result.append(NSAttributedString(string: inner, attributes: attrs))
                idx = input.index(after: close)
            } else {
                let next = input.index(after: idx)
                result.append(NSAttributedString(string: String(input[idx..<next]), attributes: baseAttrs))
                idx = next
            }
        }
        return result
    }

    private static func renderAttributedStringToPDF(
        _ attributed: NSAttributedString,
        destinationURL: URL,
        pageSize: DocumentPageSize,
        title: String?,
        author: String?
    ) throws -> Int {
        var mediaBox = CGRect(x: 0, y: 0, width: pageSize.widthPoints, height: pageSize.heightPoints)
        var auxInfo: [CFString: Any] = [
            kCGPDFContextCreator: "OpenBot PDF & Word Office Suite"
        ]
        if let title { auxInfo[kCGPDFContextTitle] = title }
        if let author { auxInfo[kCGPDFContextAuthor] = author }

        guard let context = CGContext(destinationURL as CFURL, mediaBox: &mediaBox, auxInfo as CFDictionary) else {
            throw DocumentOfficePluginError.operationFailed("Could not initialize PDF context at \(destinationURL.path).")
        }

        let framesetter = CTFramesetterCreateWithAttributedString(attributed as CFAttributedString)
        let marginX: CGFloat = 54
        let marginTop: CGFloat = 54
        let marginBottom: CGFloat = 54
        let textRect = CGRect(
            x: marginX,
            y: marginBottom,
            width: mediaBox.width - marginX * 2,
            height: mediaBox.height - marginTop - marginBottom
        )

        var currentIndex: CFIndex = 0
        let totalLength = attributed.length
        var pageCount = 0

        repeat {
            context.beginPDFPage(nil)
            pageCount += 1

            let path = CGPath(rect: textRect, transform: nil)
            let frame = CTFramesetterCreateFrame(framesetter, CFRange(location: currentIndex, length: 0), path, nil)
            CTFrameDraw(frame, context)

            // Subtle page number in footer
            let footerStr = NSAttributedString(
                string: "Page \(pageCount)",
                attributes: [
                    .font: NSFont.systemFont(ofSize: 8.5),
                    .foregroundColor: NSColor(calibratedWhite: 0.48, alpha: 1.0)
                ]
            )
            let line = CTLineCreateWithAttributedString(footerStr as CFAttributedString)
            let lineBounds = CTLineGetBoundsWithOptions(line, [])
            context.textPosition = CGPoint(
                x: (mediaBox.width - lineBounds.width) / 2.0,
                y: 26
            )
            CTLineDraw(line, context)

            context.endPDFPage()

            let visibleRange = CTFrameGetVisibleStringRange(frame)
            if visibleRange.length <= 0 {
                break
            }
            currentIndex += visibleRange.length
        } while currentIndex < totalLength && pageCount < 500

        context.closePDF()
        return pageCount
    }

    // MARK: - Markdown to Styled HTML (for Native DOCX / RTF / HTML)

    public static func markdownToHTMLDocument(markdown: String, title: String?) -> String {
        let safeTitle = escapeHTML(title ?? "Document")
        let titleHeading = (title?.isEmpty == false) ? "<h1>\(safeTitle)</h1>\n" : ""
        let body = markdownBodyToHTML(markdown)
        return """
        <!DOCTYPE html>
        <html>
        <head>
        <meta charset="utf-8">
        <title>\(safeTitle)</title>
        <style>
        body { font-family: -apple-system, Helvetica, Arial, sans-serif; font-size: 11pt; line-height: 1.5; color: #1a1a1a; margin: 24px; }
        h1 { font-size: 20pt; margin-bottom: 10px; }
        h2 { font-size: 15pt; margin-top: 16px; margin-bottom: 6px; }
        h3 { font-size: 12.5pt; margin-top: 12px; margin-bottom: 4px; }
        p { margin: 0 0 8px 0; }
        ul, ol { margin: 4px 0 10px 22px; }
        code { font-family: Menlo, monospace; font-size: 9.5pt; background: #f3f4f6; padding: 1px 4px; }
        pre { font-family: Menlo, monospace; font-size: 9.5pt; background: #f3f4f6; padding: 10px; border-radius: 4px; }
        table { border-collapse: collapse; margin: 10px 0; width: 100%; }
        th, td { border: 1px solid #d0d7de; padding: 6px 8px; text-align: left; }
        th { background: #f6f8fa; font-weight: bold; }
        </style>
        </head>
        <body>
        \(titleHeading)\(body)
        </body>
        </html>
        """
    }

    public static func markdownBodyToHTML(_ markdown: String) -> String {
        let lines = markdown.components(separatedBy: .newlines)
        var html: [String] = []
        var inUL = false
        var inCode = false
        var codeBuffer: [String] = []
        var tableLines: [String] = []

        func closeList() {
            if inUL {
                html.append("</ul>")
                inUL = false
            }
        }

        func flushTable() {
            guard !tableLines.isEmpty else { return }
            defer { tableLines.removeAll() }
            let rows = tableLines.map { line -> [String] in
                line.trimmingCharacters(in: CharacterSet(charactersIn: "| "))
                    .split(separator: "|", omittingEmptySubsequences: false)
                    .map { $0.trimmingCharacters(in: .whitespaces) }
            }
            guard !rows.isEmpty else { return }
            html.append("<table>")
            for (idx, row) in rows.enumerated() {
                if idx == 1 && row.allSatisfy({ $0.allSatisfy { ch in ch == "-" || ch == ":" || ch == " " } && !$0.isEmpty }) {
                    continue
                }
                let tag = idx == 0 ? "th" : "td"
                let cells = row.map { "<\(tag)>\(inlineMarkdownToHTML($0))</\(tag)>" }.joined()
                html.append("<tr>\(cells)</tr>")
            }
            html.append("</table>")
        }

        for rawLine in lines {
            let trimmed = rawLine.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("```") {
                closeList()
                flushTable()
                if inCode {
                    html.append("<pre><code>\(escapeHTML(codeBuffer.joined(separator: "\n")))</code></pre>")
                    codeBuffer.removeAll()
                    inCode = false
                } else {
                    inCode = true
                }
                continue
            }
            if inCode {
                codeBuffer.append(rawLine)
                continue
            }

            if trimmed.hasPrefix("|") && trimmed.contains("|") && trimmed.count > 2 {
                closeList()
                tableLines.append(trimmed)
                continue
            } else {
                flushTable()
            }

            if trimmed.isEmpty {
                closeList()
                continue
            }

            if trimmed == "---" || trimmed == "***" {
                closeList()
                html.append("<hr>")
            } else if trimmed.hasPrefix("### ") {
                closeList()
                html.append("<h3>\(inlineMarkdownToHTML(String(trimmed.dropFirst(4))))</h3>")
            } else if trimmed.hasPrefix("## ") {
                closeList()
                html.append("<h2>\(inlineMarkdownToHTML(String(trimmed.dropFirst(3))))</h2>")
            } else if trimmed.hasPrefix("# ") {
                closeList()
                html.append("<h1>\(inlineMarkdownToHTML(String(trimmed.dropFirst(2))))</h1>")
            } else if trimmed.hasPrefix("- ") || trimmed.hasPrefix("* ") {
                if !inUL {
                    html.append("<ul>")
                    inUL = true
                }
                html.append("<li>\(inlineMarkdownToHTML(String(trimmed.dropFirst(2))))</li>")
            } else {
                closeList()
                html.append("<p>\(inlineMarkdownToHTML(trimmed))</p>")
            }
        }

        closeList()
        flushTable()
        if inCode && !codeBuffer.isEmpty {
            html.append("<pre><code>\(escapeHTML(codeBuffer.joined(separator: "\n")))</code></pre>")
        }
        return html.joined(separator: "\n")
    }

    private static func inlineMarkdownToHTML(_ text: String) -> String {
        var escaped = escapeHTML(text)
        escaped = replacingRegex(escaped, pattern: #"\*\*(.+?)\*\*"#, template: "<strong>$1</strong>")
        escaped = replacingRegex(escaped, pattern: #"`([^`]+)`"#, template: "<code>$1</code>")
        escaped = replacingRegex(escaped, pattern: #"\*(.+?)\*"#, template: "<em>$1</em>")
        return escaped
    }

    private static func replacingRegex(_ input: String, pattern: String, template: String) -> String {
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return input }
        let range = NSRange(location: 0, length: (input as NSString).length)
        return regex.stringByReplacingMatches(in: input, range: range, withTemplate: template)
    }

    public static func escapeHTML(_ text: String) -> String {
        text
            .replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
    }

    // MARK: - Native textutil & OOXML Helpers

    private func readWithTextutil(path: String) async throws -> String {
        guard let textutil = findExecutable(named: "textutil", extraCandidates: ["/usr/bin/textutil"]) else {
            throw DocumentOfficePluginError.missingTool("textutil")
        }
        return try await runProcess(executable: textutil, arguments: ["-convert", "txt", "-stdout", path])
    }

    private func readXlsxNatively(path: String) async throws -> String {
        guard let unzip = findExecutable(named: "unzip", extraCandidates: ["/usr/bin/unzip"]) else {
            throw DocumentOfficePluginError.missingTool("unzip")
        }
        let sharedXML = (try? await runProcess(executable: unzip, arguments: ["-p", path, "xl/sharedStrings.xml"])) ?? ""
        let sharedStrings = extractXMLTagTexts(xml: sharedXML, tag: "t")
        let listing = try await runProcess(executable: unzip, arguments: ["-Z1", path])
        let sheets = listing
            .components(separatedBy: .newlines)
            .filter { $0.hasPrefix("xl/worksheets/sheet") && $0.hasSuffix(".xml") }
            .sorted()

        var sections: [String] = []
        for (idx, sheet) in sheets.enumerated() {
            let xml = (try? await runProcess(executable: unzip, arguments: ["-p", path, sheet])) ?? ""
            let values = extractXMLTagTexts(xml: xml, tag: "v")
            var resolved: [String] = []
            for v in values.prefix(2000) {
                if let i = Int(v), i >= 0, i < sharedStrings.count {
                    resolved.append(sharedStrings[i])
                } else {
                    resolved.append(v)
                }
            }
            sections.append("--- Sheet \(idx + 1) (\(sheet)) ---\n\(resolved.joined(separator: " | "))")
        }
        return sections.isEmpty ? "(No extractable sheet data)" : sections.joined(separator: "\n\n")
    }

    private func readPptxNatively(path: String) async throws -> String {
        guard let unzip = findExecutable(named: "unzip", extraCandidates: ["/usr/bin/unzip"]) else {
            throw DocumentOfficePluginError.missingTool("unzip")
        }
        let listing = try await runProcess(executable: unzip, arguments: ["-Z1", path])
        let slides = listing
            .components(separatedBy: .newlines)
            .filter { $0.hasPrefix("ppt/slides/slide") && $0.hasSuffix(".xml") }
            .sorted { lhs, rhs in
                let lNum = Int(lhs.filter(\.isNumber)) ?? 0
                let rNum = Int(rhs.filter(\.isNumber)) ?? 0
                return lNum < rNum
            }

        var sections: [String] = []
        for (idx, slide) in slides.enumerated() {
            let xml = (try? await runProcess(executable: unzip, arguments: ["-p", path, slide])) ?? ""
            let texts = extractXMLTagTexts(xml: xml, tag: "a:t")
            sections.append("--- Slide \(idx + 1) ---\n\(texts.joined(separator: "\n"))")
        }
        return sections.isEmpty ? "(No extractable slide text)" : sections.joined(separator: "\n\n")
    }

    private func extractXMLTagTexts(xml: String, tag: String) -> [String] {
        let escaped = NSRegularExpression.escapedPattern(for: tag)
        let pattern = "<\(escaped)(?:\\s[^>]*)?>([\\s\\S]*?)</\(escaped)>"
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return [] }
        let ns = xml as NSString
        let matches = regex.matches(in: xml, range: NSRange(location: 0, length: ns.length))
        return matches.compactMap { m in
            guard m.numberOfRanges >= 2 else { return nil }
            let raw = ns.substring(with: m.range(at: 1))
                .replacingOccurrences(of: "&amp;", with: "&")
                .replacingOccurrences(of: "&lt;", with: "<")
                .replacingOccurrences(of: "&gt;", with: ">")
                .replacingOccurrences(of: "&quot;", with: "\"")
                .replacingOccurrences(of: "&apos;", with: "'")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            return raw.isEmpty ? nil : raw
        }
    }

    // MARK: - Optional Python Office Runtime Bridges

    private func readDocxWithPython(path: String) async throws -> String {
        let script = """
        import sys, docx
        doc = docx.Document(sys.argv[1])
        out = []
        for p in doc.paragraphs:
            t = p.text.strip()
            if t:
                style = (p.style.name if p.style else '') or ''
                if style.startswith('Heading'):
                    out.append(f'## {t}')
                else:
                    out.append(t)
        for ti, table in enumerate(doc.tables):
            out.append(f'\\n[Table {ti + 1}]')
            for row in table.rows:
                out.append(' | '.join(cell.text.strip().replace('\\n', ' ') for cell in row.cells))
        print('\\n\\n'.join(out))
        """
        return try await runProcess(executable: venvPythonURL().path, arguments: ["-c", script, path])
    }

    private func readXlsxWithPython(path: String) async throws -> String {
        let script = """
        import sys, openpyxl
        wb = openpyxl.load_workbook(sys.argv[1], data_only=True, read_only=True)
        out = []
        for name in wb.sheetnames:
            ws = wb[name]
            out.append(f'--- Sheet: {name} ---')
            for row in ws.iter_rows(values_only=True):
                vals = [str(v) if v is not None else '' for v in row]
                if any(vals):
                    out.append(' | '.join(vals))
        print('\\n'.join(out))
        """
        return try await runProcess(executable: venvPythonURL().path, arguments: ["-c", script, path])
    }

    private func readPptxWithPython(path: String) async throws -> String {
        let script = """
        import sys, pptx
        prs = pptx.Presentation(sys.argv[1])
        out = []
        for idx, slide in enumerate(prs.slides, 1):
            lines = []
            for shape in slide.shapes:
                if shape.has_text_frame:
                    t = shape.text_frame.text.strip()
                    if t:
                        lines.append(t)
            out.append(f'--- Slide {idx} ---\\n' + '\\n'.join(lines))
        print('\\n\\n'.join(out))
        """
        return try await runProcess(executable: venvPythonURL().path, arguments: ["-c", script, path])
    }

    private func createDocxWithPython(
        markdown: String,
        title: String?,
        author: String?,
        outputPath: String
    ) async throws {
        let payload: [String: Any] = [
            "markdown": markdown,
            "title": title ?? "",
            "author": author ?? "",
            "output_path": outputPath
        ]
        let payloadData = try JSONSerialization.data(withJSONObject: payload)
        let tmpJSON = FileManager.default.temporaryDirectory
            .appendingPathComponent("openbot-docx-in-\(UUID().uuidString.prefix(8)).json")
        try payloadData.write(to: tmpJSON, options: .atomic)
        defer { try? FileManager.default.removeItem(at: tmpJSON) }

        let script = """
        import json, sys, docx
        cfg = json.load(open(sys.argv[1], 'r', encoding='utf-8'))
        doc = docx.Document()
        if cfg.get('title'):
            doc.core_properties.title = cfg['title']
            doc.add_heading(cfg['title'], level=0)
        if cfg.get('author'):
            doc.core_properties.author = cfg['author']
        lines = cfg.get('markdown', '').splitlines()
        table_buf = []
        def flush_table():
            if not table_buf:
                return
            rows = [[c.strip() for c in ln.strip('| ').split('|')] for ln in table_buf]
            filtered = []
            for i, r in enumerate(rows):
                if i == 1 and all(set(c) <= set('-: ') and c for c in r):
                    continue
                filtered.append(r)
            if filtered:
                cols = max(len(r) for r in filtered)
                tbl = doc.add_table(rows=len(filtered), cols=cols)
                tbl.style = 'Table Grid'
                for ri, r in enumerate(filtered):
                    for ci, val in enumerate(r):
                        tbl.cell(ri, ci).text = val
            table_buf.clear()
        for raw in lines:
            s = raw.strip()
            if s.startswith('|') and '|' in s[1:]:
                table_buf.append(s)
                continue
            flush_table()
            if not s:
                continue
            if s.startswith('### '):
                doc.add_heading(s[4:], level=3)
            elif s.startswith('## '):
                doc.add_heading(s[3:], level=2)
            elif s.startswith('# '):
                doc.add_heading(s[2:], level=1)
            elif s.startswith('- ') or s.startswith('* '):
                doc.add_paragraph(s[2:], style='List Bullet')
            else:
                doc.add_paragraph(s)
        flush_table()
        doc.save(cfg['output_path'])
        """
        _ = try await runProcess(executable: venvPythonURL().path, arguments: ["-c", script, tmpJSON.path])
    }

    private func editDocxWithPython(
        inputPath: String,
        outputPath: String,
        appendText: String?,
        findText: String?,
        replaceText: String
    ) async throws -> Int {
        let payload: [String: Any] = [
            "input_path": inputPath,
            "output_path": outputPath,
            "append_text": appendText ?? "",
            "find_text": findText ?? "",
            "replace_text": replaceText
        ]
        let payloadData = try JSONSerialization.data(withJSONObject: payload)
        let tmpJSON = FileManager.default.temporaryDirectory
            .appendingPathComponent("openbot-docx-edit-\(UUID().uuidString.prefix(8)).json")
        try payloadData.write(to: tmpJSON, options: .atomic)
        defer { try? FileManager.default.removeItem(at: tmpJSON) }

        let script = """
        import json, sys, docx
        cfg = json.load(open(sys.argv[1], 'r', encoding='utf-8'))
        doc = docx.Document(cfg['input_path'])
        count = 0
        needle = cfg.get('find_text', '')
        repl = cfg.get('replace_text', '')
        if needle:
            for p in doc.paragraphs:
                if needle in p.text:
                    count += p.text.count(needle)
                    p.text = p.text.replace(needle, repl)
            for t in doc.tables:
                for row in t.rows:
                    for cell in row.cells:
                        if needle in cell.text:
                            count += cell.text.count(needle)
                            cell.text = cell.text.replace(needle, repl)
        extra = cfg.get('append_text', '').strip()
        if extra:
            for line in extra.splitlines():
                s = line.strip()
                if not s:
                    continue
                if s.startswith('### '):
                    doc.add_heading(s[4:], level=3)
                elif s.startswith('## '):
                    doc.add_heading(s[3:], level=2)
                elif s.startswith('# '):
                    doc.add_heading(s[2:], level=1)
                elif s.startswith('- ') or s.startswith('* '):
                    doc.add_paragraph(s[2:], style='List Bullet')
                else:
                    doc.add_paragraph(s)
        doc.save(cfg['output_path'])
        print(count)
        """
        let out = try await runProcess(executable: venvPythonURL().path, arguments: ["-c", script, tmpJSON.path])
        return Int(out.trimmingCharacters(in: .whitespacesAndNewlines)) ?? 0
    }

    // MARK: - Search & Outline Helpers

    private func extractOutlineItems(from root: PDFOutline?, maxItems: Int) -> [String] {
        guard let root else { return [] }
        var items: [String] = []
        func walk(_ node: PDFOutline, depth: Int) {
            for i in 0..<node.numberOfChildren {
                guard items.count < maxItems, let child = node.child(at: i) else { break }
                if let label = nonEmpty(child.label) {
                    let prefix = String(repeating: "  ", count: depth)
                    items.append("\(prefix)\(label)")
                }
                walk(child, depth: depth + 1)
            }
        }
        walk(root, depth: 0)
        return items
    }

    private func findSnippets(in text: String, query: String, limit: Int) -> [String] {
        guard limit > 0 else { return [] }
        var results: [String] = []
        var searchStart = text.startIndex
        while results.count < limit,
              searchStart < text.endIndex,
              let range = text.range(of: query, options: [.caseInsensitive], range: searchStart..<text.endIndex) {
            let start = text.index(range.lowerBound, offsetBy: -70, limitedBy: text.startIndex) ?? text.startIndex
            let end = text.index(range.upperBound, offsetBy: 90, limitedBy: text.endIndex) ?? text.endIndex
            let snippet = String(text[start..<end])
                .replacingOccurrences(of: "\n", with: " ")
                .replacingOccurrences(of: "\r", with: " ")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            results.append("…\(snippet)…")
            searchStart = range.upperBound
        }
        return results
    }

    // MARK: - Executable & Process Helpers

    private func findSitePackagesDirectory(in venvDir: URL) -> URL? {
        let libDir = venvDir.appendingPathComponent("lib", isDirectory: true)
        guard let entries = try? FileManager.default.contentsOfDirectory(at: libDir, includingPropertiesForKeys: nil) else {
            return nil
        }
        for entry in entries where entry.lastPathComponent.hasPrefix("python") {
            let sp = entry.appendingPathComponent("site-packages", isDirectory: true)
            if FileManager.default.fileExists(atPath: sp.path) {
                return sp
            }
        }
        return nil
    }

    private func findExecutable(named name: String, extraCandidates: [String]) -> String? {
        let fm = FileManager.default
        for candidate in extraCandidates where fm.isExecutableFile(atPath: candidate) {
            return candidate
        }
        if let pathEnv = ProcessInfo.processInfo.environment["PATH"] {
            for dir in pathEnv.split(separator: ":") {
                let candidate = URL(fileURLWithPath: String(dir)).appendingPathComponent(name).path
                if fm.isExecutableFile(atPath: candidate) {
                    return candidate
                }
            }
        }
        return nil
    }

    private func runProcess(
        executable: String,
        arguments: [String],
        onOutput: (@Sendable (String) -> Void)? = nil
    ) async throws -> String {
        try await withCheckedThrowingContinuation { continuation in
            let process = Process()
            process.executableURL = URL(fileURLWithPath: executable)
            process.arguments = arguments

            let stdoutPipe = Pipe()
            let stderrPipe = Pipe()
            process.standardOutput = stdoutPipe
            process.standardError = stderrPipe

            final class OutputBox: @unchecked Sendable {
                private let lock = NSLock()
                var stdout = Data()
                var stderr = Data()
                func appendStdout(_ data: Data) { lock.lock(); stdout.append(data); lock.unlock() }
                func appendStderr(_ data: Data) { lock.lock(); stderr.append(data); lock.unlock() }
            }
            let box = OutputBox()

            stdoutPipe.fileHandleForReading.readabilityHandler = { handle in
                let data = handle.availableData
                guard !data.isEmpty else { return }
                box.appendStdout(data)
                if let onOutput, let text = String(data: data, encoding: .utf8) {
                    for line in text.components(separatedBy: .newlines) where !line.trimmingCharacters(in: .whitespaces).isEmpty {
                        onOutput(line)
                    }
                }
            }
            stderrPipe.fileHandleForReading.readabilityHandler = { handle in
                let data = handle.availableData
                guard !data.isEmpty else { return }
                box.appendStderr(data)
                if let onOutput, let text = String(data: data, encoding: .utf8) {
                    for line in text.components(separatedBy: .newlines) where !line.trimmingCharacters(in: .whitespaces).isEmpty {
                        onOutput(line)
                    }
                }
            }

            process.terminationHandler = { proc in
                stdoutPipe.fileHandleForReading.readabilityHandler = nil
                stderrPipe.fileHandleForReading.readabilityHandler = nil
                let remOut = stdoutPipe.fileHandleForReading.readDataToEndOfFile()
                let remErr = stderrPipe.fileHandleForReading.readDataToEndOfFile()
                if !remOut.isEmpty { box.appendStdout(remOut) }
                if !remErr.isEmpty { box.appendStderr(remErr) }

                let stdoutStr = String(data: box.stdout, encoding: .utf8) ?? ""
                let stderrStr = String(data: box.stderr, encoding: .utf8) ?? ""

                if proc.terminationStatus == 0 {
                    continuation.resume(returning: stdoutStr)
                } else {
                    let detail = stderrStr.trimmingCharacters(in: .whitespacesAndNewlines)
                    let fallback = stdoutStr.trimmingCharacters(in: .whitespacesAndNewlines)
                    let msg = detail.isEmpty ? (fallback.isEmpty ? "exit code \(proc.terminationStatus)" : fallback) : detail
                    continuation.resume(throwing: DocumentOfficePluginError.operationFailed("\(URL(fileURLWithPath: executable).lastPathComponent) failed: \(msg)"))
                }
            }

            do {
                try process.run()
            } catch {
                continuation.resume(throwing: DocumentOfficePluginError.operationFailed("Failed to launch \(executable): \(error.localizedDescription)"))
            }
        }
    }
}
