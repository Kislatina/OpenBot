import OpenBotCore
import SwiftUI

struct DocumentOfficeView: View {
    @Environment(AppState.self) private var state
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        @Bindable var bindableState = state

        OBPageContainer {
            OBPageHeader(
                title: "PDF & Word Office Suite",
                subtitle: "Read, search, create, edit, merge, split, and convert PDF, Word (.docx/.doc/.rtf), and Office files"
            ) {
                HStack(spacing: 10) {
                    OBStatusBadge(
                        text: headerStatusText,
                        color: headerStatusColor
                    )

                    Button {
                        state.refreshDocumentOfficeEnvironment()
                    } label: {
                        Label("Refresh", systemImage: "arrow.clockwise")
                    }
                    .buttonStyle(.bordered).controlSize(.small)
                }
            }

            if let message = state.documentOfficeStatusMessage, !message.isEmpty {
                OBInlineNotice(
                    message: message,
                    tone: message.lowercased().contains("error") || message.lowercased().contains("failed") ? .warning : .info
                ) {
                    state.documentOfficeStatusMessage = nil
                }
            }

            // MARK: - General Settings

            OBSection(
                "Document & Office Capabilities",
                footer: "Gives the agent native `doc_query` tools to read, inspect, search, create, edit, merge, split, rotate, render, and convert PDF, Word (.docx/.doc/.rtf), Markdown/HTML, and Office (.xlsx/.pptx) documents."
            ) {
                OBRow(
                    title: "Enable PDF & Word Office Suite",
                    subtitle: "Allow the agent to work with PDFs, Word documents, and Office files"
                ) {
                    Toggle("Enable PDF & Word Office Suite", isOn: $bindableState.config.documentOfficePlugin.enabled)
                        .labelsHidden()
                        .toggleStyle(.switch)
                        .onChange(of: state.config.documentOfficePlugin.enabled) { _, _ in
                            state.savePreference(\.documentOfficePlugin.enabled)
                        }
                }

                OBDivider()

                OBRow(
                    title: "Allow Document Creation & Editing",
                    subtitle: "Create PDF and .docx files from Markdown, edit .docx files, and merge/split/rotate PDFs"
                ) {
                    Toggle("Allow Document Creation & Editing", isOn: $bindableState.config.documentOfficePlugin.allowDocumentCreationAndEditing)
                        .labelsHidden()
                        .toggleStyle(.switch)
                        .onChange(of: state.config.documentOfficePlugin.allowDocumentCreationAndEditing) { _, _ in
                            state.savePreference(\.documentOfficePlugin.allowDocumentCreationAndEditing)
                        }
                }

                OBDivider()

                OBRow(
                    title: "Allow Format Conversion",
                    subtitle: "Convert between PDF, DOCX, DOC, RTF, ODT, HTML, Markdown, and TXT"
                ) {
                    Toggle("Allow Format Conversion", isOn: $bindableState.config.documentOfficePlugin.allowFormatConversion)
                        .labelsHidden()
                        .toggleStyle(.switch)
                        .onChange(of: state.config.documentOfficePlugin.allowFormatConversion) { _, _ in
                            state.savePreference(\.documentOfficePlugin.allowFormatConversion)
                        }
                }

                OBDivider()

                OBRow(
                    title: "Default PDF Page Size",
                    subtitle: "Used when creating PDFs without an explicit page size"
                ) {
                    Picker("Page Size", selection: $bindableState.config.documentOfficePlugin.defaultPageSize) {
                        ForEach(DocumentPageSize.allCases) { size in
                            Text(size.displayName).tag(size)
                        }
                    }
                    .labelsHidden()
                    .frame(width: 190)
                    .onChange(of: state.config.documentOfficePlugin.defaultPageSize) { _, _ in
                        state.savePreference(\.documentOfficePlugin.defaultPageSize)
                    }
                }

                OBDivider()

                OBRow(
                    title: "Default Output Folder",
                    subtitle: state.config.documentOfficePlugin.outputDirectoryPath
                ) {
                    Button {
                        state.revealDocumentOutputDirectory()
                    } label: {
                        Label("Open in Finder", systemImage: "folder")
                    }
                    .buttonStyle(.bordered).controlSize(.small)
                }
            }

            // MARK: - Native & Optional Python Office Runtime

            OBSection(
                "Engines & CLI Tools",
                footer: "Apple PDFKit, CoreText, and macOS `textutil` work out-of-the-box with zero setup. Installing the optional isolated Python Office runtime adds rich `.docx` table editing, `pdfplumber`, `reportlab`, `openpyxl`, and `python-pptx`."
            ) {
                OBRow(
                    title: "Native macOS Engine (PDFKit + CoreText + textutil)",
                    subtitle: state.documentOfficeEnv.textutilPath ?? "PDFKit ready"
                ) {
                    OBTag(
                        text: state.documentOfficeEnv.isNativeReady ? "Ready" : "Partial",
                        tint: state.documentOfficeEnv.isNativeReady ? OBColor.positive : OBColor.warning
                    )
                }

                OBDivider()

                OBRow(
                    title: "Optional Python Office Runtime",
                    subtitle: state.documentOfficeEnv.isPythonOfficeReady
                        ? "python-docx, pypdf, pdfplumber, reportlab, openpyxl, python-pptx installed"
                        : "Not installed — native macOS fallback is active"
                ) {
                    HStack(spacing: 8) {
                        OBTag(
                            text: state.documentOfficeEnv.isPythonOfficeReady ? "Installed" : "Optional",
                            tint: state.documentOfficeEnv.isPythonOfficeReady ? OBColor.positive : .secondary
                        )

                        Button {
                            Task { await state.installDocumentOfficeRuntime() }
                        } label: {
                            HStack(spacing: 6) {
                                if state.isInstallingDocumentRuntime {
                                    ProgressView().controlSize(.small)
                                }
                                Text(state.documentOfficeEnv.isPythonOfficeReady ? "Update Runtime" : "Install Python Office")
                            }
                        }
                        .buttonStyle(.borderedProminent).controlSize(.small)
                        .disabled(state.isInstallingDocumentRuntime)
                    }
                }

                OBDivider()

                OBRow(
                    title: "Optional CLI Utilities",
                    subtitle: detectedCLISummary
                ) {
                    OBTag(
                        text: detectedCLICount > 0 ? "\(detectedCLICount) Detected" : "None",
                        tint: detectedCLICount > 0 ? OBColor.info : .secondary
                    )
                }

                if !state.documentRuntimeInstallLogs.isEmpty {
                    OBDivider()
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Installer Output")
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundStyle(.secondary)
                        ScrollView {
                            Text(state.documentRuntimeInstallLogs)
                                .font(.system(size: 11, design: .monospaced))
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .textSelection(.enabled)
                        }
                        .frame(maxHeight: 130)
                        .padding(8)
                        .background(
                            RoundedRectangle(cornerRadius: OBRadius.control, style: .continuous)
                                .fill(OBColor.surfaceSubtle(scheme))
                        )
                    }
                    .padding(14)
                }
            }

            // MARK: - Safety & Command Approval Integration

            OBSection(
                "Safety & Command Approval",
                footer: "Managed in Security → Action Permission Presets. Prefix rules only auto-approve single clean commands without shell chaining and never override high or critical risks."
            ) {
                let bundleEnabled = state.actionPermissionState.enabledPresetBundleIDs.contains("document_office_tools")
                OBRow(
                    title: "Pre-Approved Bundle: PDF & Word Document Tools",
                    subtitle: "textutil, pdfinfo, pdftotext, pdfimages, qpdf, pandoc, soffice, and isolated Office Python runner"
                ) {
                    Toggle("Pre-Approved Bundle: PDF & Word Document Tools", isOn: Binding(
                        get: { bundleEnabled },
                        set: { newValue in
                            state.setPermissionPresetBundle("document_office_tools", enabled: newValue)
                        }
                    ))
                    .labelsHidden()
                    .toggleStyle(.switch)
                }
            }
        }
    }

    private var headerStatusText: String {
        guard state.config.documentOfficePlugin.enabled else { return "Disabled" }
        if state.documentOfficeEnv.isPythonOfficeReady { return "Full Office Ready" }
        if state.documentOfficeEnv.isNativeReady { return "Native Ready" }
        return "Partial"
    }

    private var headerStatusColor: Color {
        guard state.config.documentOfficePlugin.enabled else { return .secondary }
        return state.documentOfficeEnv.isNativeReady ? OBColor.positive : OBColor.warning
    }

    private var detectedCLICount: Int {
        [
            state.documentOfficeEnv.pandocPath,
            state.documentOfficeEnv.qpdfPath,
            state.documentOfficeEnv.pdftotextPath,
            state.documentOfficeEnv.sofficePath
        ].compactMap { $0 }.count
    }

    private var detectedCLISummary: String {
        let items: [(String, String?)] = [
            ("pandoc", state.documentOfficeEnv.pandocPath),
            ("qpdf", state.documentOfficeEnv.qpdfPath),
            ("pdftotext", state.documentOfficeEnv.pdftotextPath),
            ("soffice", state.documentOfficeEnv.sofficePath)
        ]
        let found = items.compactMap { $0.1 != nil ? $0.0 : nil }
        if found.isEmpty {
            return "Optional Homebrew tools (pandoc, qpdf, poppler, libreoffice) not detected — native PDFKit + textutil work without them."
        }
        return "Detected: \(found.joined(separator: ", "))"
    }
}
