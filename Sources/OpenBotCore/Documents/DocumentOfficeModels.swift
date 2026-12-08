import Foundation

// MARK: - Document & Office Formats

public enum DocumentFormat: String, Codable, CaseIterable, Equatable, Sendable, Identifiable {
    case pdf = "pdf"
    case docx = "docx"
    case doc = "doc"
    case rtf = "rtf"
    case odt = "odt"
    case html = "html"
    case markdown = "md"
    case txt = "txt"
    case xlsx = "xlsx"
    case pptx = "pptx"
    case csv = "csv"

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .pdf: "PDF Document (.pdf)"
        case .docx: "Microsoft Word (.docx)"
        case .doc: "Legacy Word (.doc)"
        case .rtf: "Rich Text (.rtf)"
        case .odt: "OpenDocument Text (.odt)"
        case .html: "HTML Document (.html)"
        case .markdown: "Markdown (.md)"
        case .txt: "Plain Text (.txt)"
        case .xlsx: "Excel Spreadsheet (.xlsx)"
        case .pptx: "PowerPoint Deck (.pptx)"
        case .csv: "CSV Table (.csv)"
        }
    }

    public static func detect(fromPath path: String) -> DocumentFormat? {
        let ext = URL(fileURLWithPath: path).pathExtension.lowercased()
        switch ext {
        case "pdf": return .pdf
        case "docx": return .docx
        case "doc": return .doc
        case "rtf", "rtfd": return .rtf
        case "odt": return .odt
        case "html", "htm": return .html
        case "md", "markdown": return .markdown
        case "txt", "text", "log": return .txt
        case "xlsx": return .xlsx
        case "pptx": return .pptx
        case "csv", "tsv": return .csv
        default: return nil
        }
    }

    public static func parse(_ raw: String) -> DocumentFormat? {
        let normalized = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
            .trimmingCharacters(in: CharacterSet(charactersIn: "."))
        switch normalized {
        case "pdf": return .pdf
        case "docx", "word": return .docx
        case "doc": return .doc
        case "rtf": return .rtf
        case "odt": return .odt
        case "html", "htm": return .html
        case "md", "markdown": return .markdown
        case "txt", "text": return .txt
        case "xlsx", "excel": return .xlsx
        case "pptx", "powerpoint": return .pptx
        case "csv": return .csv
        default: return nil
        }
    }
}

public enum DocumentPageSize: String, Codable, CaseIterable, Equatable, Sendable, Identifiable {
    case a4 = "a4"
    case letter = "letter"

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .a4: "A4 (210 × 297 mm)"
        case .letter: "US Letter (8.5 × 11 in)"
        }
    }

    /// Standard PDF point dimensions (72 pt = 1 inch).
    public var widthPoints: Double {
        switch self {
        case .a4: 595.28
        case .letter: 612.0
        }
    }

    public var heightPoints: Double {
        switch self {
        case .a4: 841.89
        case .letter: 792.0
        }
    }

    public static func parse(_ raw: String?) -> DocumentPageSize? {
        guard let raw else { return nil }
        switch raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
        case "a4": return .a4
        case "letter", "us_letter", "us-letter": return .letter
        default: return nil
        }
    }
}

// MARK: - Plugin Configuration

public struct DocumentOfficePluginConfig: Codable, Equatable, Sendable {
    public var enabled: Bool
    /// Allow creating and editing PDF and Word (.docx) documents on disk.
    public var allowDocumentCreationAndEditing: Bool
    /// Allow converting documents between PDF, DOCX, DOC, RTF, HTML, Markdown, and TXT.
    public var allowFormatConversion: Bool
    /// Default directory where newly generated or converted documents are saved when no explicit output path is given.
    public var outputDirectoryPath: String
    /// Maximum characters returned when reading a document into agent context.
    public var maxExtractCharacters: Int
    /// Default page size for generated PDFs.
    public var defaultPageSize: DocumentPageSize

    public init(
        enabled: Bool = true,
        allowDocumentCreationAndEditing: Bool = true,
        allowFormatConversion: Bool = true,
        outputDirectoryPath: String = DocumentOfficePluginConfig.defaultOutputDirectoryPath(),
        maxExtractCharacters: Int = 40_000,
        defaultPageSize: DocumentPageSize = .a4
    ) {
        self.enabled = enabled
        self.allowDocumentCreationAndEditing = allowDocumentCreationAndEditing
        self.allowFormatConversion = allowFormatConversion
        self.outputDirectoryPath = outputDirectoryPath
        self.maxExtractCharacters = min(max(maxExtractCharacters, 2_000), 200_000)
        self.defaultPageSize = defaultPageSize
    }

    public static func defaultOutputDirectoryPath() -> String {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Documents", isDirectory: true)
            .appendingPathComponent("OpenBotDocuments", isDirectory: true)
            .path
    }

    private enum CodingKeys: String, CodingKey {
        case enabled
        case allowDocumentCreationAndEditing
        case allowFormatConversion
        case outputDirectoryPath
        case maxExtractCharacters
        case defaultPageSize
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.enabled = try c.decodeIfPresent(Bool.self, forKey: .enabled) ?? true
        self.allowDocumentCreationAndEditing = try c.decodeIfPresent(Bool.self, forKey: .allowDocumentCreationAndEditing) ?? true
        self.allowFormatConversion = try c.decodeIfPresent(Bool.self, forKey: .allowFormatConversion) ?? true
        self.outputDirectoryPath = try c.decodeIfPresent(String.self, forKey: .outputDirectoryPath)
            ?? Self.defaultOutputDirectoryPath()
        let rawMax = try c.decodeIfPresent(Int.self, forKey: .maxExtractCharacters) ?? 40_000
        self.maxExtractCharacters = min(max(rawMax, 2_000), 200_000)
        self.defaultPageSize = try c.decodeIfPresent(DocumentPageSize.self, forKey: .defaultPageSize) ?? .a4
    }
}

// MARK: - Environment & Operation Results

public struct DocumentEnvironmentStatus: Equatable, Sendable {
    public let pdfKitAvailable: Bool
    public let textutilPath: String?
    public let pandocPath: String?
    public let sofficePath: String?
    public let pdftotextPath: String?
    public let qpdfPath: String?
    public let uvPath: String?
    public let pythonPath: String?
    public let venvInstalled: Bool
    public let pythonDocxInstalled: Bool
    public let pypdfInstalled: Bool
    public let reportlabInstalled: Bool
    public let openpyxlInstalled: Bool
    public let pythonPptxInstalled: Bool

    public init(
        pdfKitAvailable: Bool = true,
        textutilPath: String? = nil,
        pandocPath: String? = nil,
        sofficePath: String? = nil,
        pdftotextPath: String? = nil,
        qpdfPath: String? = nil,
        uvPath: String? = nil,
        pythonPath: String? = nil,
        venvInstalled: Bool = false,
        pythonDocxInstalled: Bool = false,
        pypdfInstalled: Bool = false,
        reportlabInstalled: Bool = false,
        openpyxlInstalled: Bool = false,
        pythonPptxInstalled: Bool = false
    ) {
        self.pdfKitAvailable = pdfKitAvailable
        self.textutilPath = textutilPath
        self.pandocPath = pandocPath
        self.sofficePath = sofficePath
        self.pdftotextPath = pdftotextPath
        self.qpdfPath = qpdfPath
        self.uvPath = uvPath
        self.pythonPath = pythonPath
        self.venvInstalled = venvInstalled
        self.pythonDocxInstalled = pythonDocxInstalled
        self.pypdfInstalled = pypdfInstalled
        self.reportlabInstalled = reportlabInstalled
        self.openpyxlInstalled = openpyxlInstalled
        self.pythonPptxInstalled = pythonPptxInstalled
    }

    /// Native macOS PDFKit + textutil work with zero extra dependencies.
    public var isNativeReady: Bool {
        pdfKitAvailable && textutilPath != nil
    }

    /// True when the optional isolated Python Office runtime is installed.
    public var isPythonOfficeReady: Bool {
        venvInstalled && pythonDocxInstalled && pypdfInstalled
    }

    public var summaryText: String {
        var parts: [String] = []
        if isNativeReady {
            parts.append("Native macOS PDFKit + textutil ready")
        }
        if isPythonOfficeReady {
            parts.append("Python Office runtime ready (python-docx, pypdf, reportlab, openpyxl, python-pptx)")
        } else {
            parts.append("Optional Python Office runtime not installed (native macOS fallback active)")
        }
        let cliTools = [
            pandocPath != nil ? "pandoc" : nil,
            qpdfPath != nil ? "qpdf" : nil,
            pdftotextPath != nil ? "pdftotext" : nil,
            sofficePath != nil ? "soffice" : nil
        ].compactMap { $0 }
        if !cliTools.isEmpty {
            parts.append("CLI tools: \(cliTools.joined(separator: ", "))")
        }
        return parts.joined(separator: " · ")
    }
}

public struct DocumentMetadata: Equatable, Sendable {
    public let filePath: String
    public let format: DocumentFormat
    public let fileSizeBytes: Int64
    public let pageCount: Int?
    public let title: String?
    public let author: String?
    public let subject: String?
    public let creator: String?
    public let isEncrypted: Bool
    public let wordCountEstimate: Int?
    public let outlineItems: [String]
    public let extraNotes: [String]

    public init(
        filePath: String,
        format: DocumentFormat,
        fileSizeBytes: Int64,
        pageCount: Int? = nil,
        title: String? = nil,
        author: String? = nil,
        subject: String? = nil,
        creator: String? = nil,
        isEncrypted: Bool = false,
        wordCountEstimate: Int? = nil,
        outlineItems: [String] = [],
        extraNotes: [String] = []
    ) {
        self.filePath = filePath
        self.format = format
        self.fileSizeBytes = fileSizeBytes
        self.pageCount = pageCount
        self.title = title
        self.author = author
        self.subject = subject
        self.creator = creator
        self.isEncrypted = isEncrypted
        self.wordCountEstimate = wordCountEstimate
        self.outlineItems = outlineItems
        self.extraNotes = extraNotes
    }
}

public struct DocumentSearchMatch: Equatable, Sendable {
    public let pageOrSection: String
    public let snippet: String

    public init(pageOrSection: String, snippet: String) {
        self.pageOrSection = pageOrSection
        self.snippet = snippet
    }
}

public struct DocumentReadResult: Equatable, Sendable {
    public let filePath: String
    public let format: DocumentFormat
    public let pageCount: Int?
    public let extractedText: String
    public let truncated: Bool
    public let totalCharacters: Int
    public let engineUsed: String

    public init(
        filePath: String,
        format: DocumentFormat,
        pageCount: Int? = nil,
        extractedText: String,
        truncated: Bool,
        totalCharacters: Int,
        engineUsed: String
    ) {
        self.filePath = filePath
        self.format = format
        self.pageCount = pageCount
        self.extractedText = extractedText
        self.truncated = truncated
        self.totalCharacters = totalCharacters
        self.engineUsed = engineUsed
    }
}

public struct DocumentOperationResult: Equatable, Sendable {
    public let action: String
    public let outputPaths: [String]
    public let summary: String
    public let engineUsed: String

    public init(
        action: String,
        outputPaths: [String],
        summary: String,
        engineUsed: String
    ) {
        self.action = action
        self.outputPaths = outputPaths
        self.summary = summary
        self.engineUsed = engineUsed
    }
}

public enum DocumentOfficePluginError: Error, LocalizedError, Sendable {
    case pluginDisabled
    case creationDisabled
    case conversionDisabled
    case fileNotFound(String)
    case unsupportedFormat(String)
    case invalidQuery(String)
    case unsafeOutputPath(String)
    case pdfLoadFailed(String)
    case invalidPageRange(String)
    case missingPythonOrUV
    case missingTool(String)
    case operationFailed(String)

    public var errorDescription: String? {
        switch self {
        case .pluginDisabled:
            return "PDF & Word Office Suite plugin is disabled in Settings."
        case .creationDisabled:
            return "Document creation and editing are disabled in PDF & Word Office Suite settings."
        case .conversionDisabled:
            return "Document format conversion is disabled in PDF & Word Office Suite settings."
        case .fileNotFound(let path):
            return "Document file not found: \(path)"
        case .unsupportedFormat(let detail):
            return "Unsupported document format: \(detail)"
        case .invalidQuery(let detail):
            return "Invalid document query: \(detail)"
        case .unsafeOutputPath(let path):
            return "Refused to write document to protected system path: \(path)"
        case .pdfLoadFailed(let path):
            return "Failed to open PDF document (corrupted or password-protected): \(path)"
        case .invalidPageRange(let raw):
            return "Invalid page range '\(raw)'. Expected format like '1-3' or '1,3,5-7'."
        case .missingPythonOrUV:
            return "Neither `uv` nor `python3` was found on this Mac to install the optional Python Office runtime."
        case .missingTool(let name):
            return "Required utility '\(name)' is not installed on this Mac."
        case .operationFailed(let detail):
            return detail
        }
    }
}
