import AppKit
import OpenBotCore
import SwiftUI

// MARK: - Color Tokens
// Neutral window surfaces keep the agent colors and status indicators distinct.

enum OBColor {
    /// Follow the user's macOS accent, including the graphite option.
    static let accent = Color(nsColor: .controlAccentColor)

    /// Semantic status tones — used strictly for real operational states.
    static let positive = Color(nsColor: .systemGreen)
    static let warning = Color(nsColor: .systemOrange)
    static let critical = Color(nsColor: .systemRed)
    static let info = Color(nsColor: .systemBlue)

    // MARK: Adaptive Neutral Grounds (Light & Dark)

    /// Primary window canvas — deep, calm, distraction-free.
    static func canvas(_ scheme: ColorScheme) -> Color {
        Color(nsColor: .windowBackgroundColor)
    }

    /// Elevated card surface — clean contrast step above canvas.
    static func surface(_ scheme: ColorScheme) -> Color {
        scheme == .dark
            ? Color(nsColor: .controlBackgroundColor).mix(with: .white, by: 0.055)
            : Color(nsColor: .textBackgroundColor)
    }

    /// Hover surface for interactive cards and rows.
    static func surfaceHover(_ scheme: ColorScheme) -> Color {
        scheme == .dark
            ? Color(red: 0.125, green: 0.132, blue: 0.148)
            : Color(red: 0.978, green: 0.980, blue: 0.986)
    }

    /// Subtle recessed surface for inset outputs, icon badges, and pills.
    static func surfaceSubtle(_ scheme: ColorScheme) -> Color {
        scheme == .dark
            ? Color.white.opacity(0.055)
            : Color.black.opacity(0.04)
    }

    /// Soft 1pt hairline border separating surfaces without visual harshness.
    static func border(_ scheme: ColorScheme) -> Color {
        scheme == .dark
            ? Color.white.opacity(0.075)
            : Color.black.opacity(0.08)
    }

    /// Slightly stronger border on hover/focus.
    static func borderStrong(_ scheme: ColorScheme) -> Color {
        scheme == .dark
            ? Color.white.opacity(0.15)
            : Color.black.opacity(0.15)
    }

    /// Internal row divider inside a grouped card.
    static func divider(_ scheme: ColorScheme) -> Color {
        scheme == .dark
            ? Color.white.opacity(0.065)
            : Color.black.opacity(0.065)
    }

    /// Always-legible dark terminal console surface.
    static let consoleBackground = Color(red: 0.075, green: 0.080, blue: 0.092)
    static let consoleHeader = Color(red: 0.105, green: 0.112, blue: 0.128)
    static let consoleBorder = Color.white.opacity(0.10)
    static let consoleText = Color(red: 0.89, green: 0.91, blue: 0.95)
    static let consoleMuted = Color(red: 0.56, green: 0.60, blue: 0.68)
}

// MARK: - Spatial & Radius Scale (Strict 4pt / 8pt Grid)

enum OBSpace {
    static let xs: CGFloat = 4
    static let sm: CGFloat = 8
    static let md: CGFloat = 12
    static let lg: CGFloat = 16
    static let xl: CGFloat = 24
    static let xxl: CGFloat = 32

    static let pageMaxWidth: CGFloat = 840
    static let pagePadding: CGFloat = 30
}

enum OBRadius {
    static let hero: CGFloat = 22
    static let card: CGFloat = 16
    static let control: CGFloat = 10
    static let badge: CGFloat = 6
}

// MARK: - Motion and materials

/// Reads both settings at the point of use, including sheets and separate panels.
@propertyWrapper
struct OBReducedMotion: DynamicProperty {
    @Environment(\.accessibilityReduceMotion) private var system
    @AppStorage("reduceAnimations") private var local = false
    var wrappedValue: Bool { system || local }
}

@propertyWrapper
struct OBOpaquePanels: DynamicProperty {
    @Environment(\.accessibilityReduceTransparency) private var system
    @AppStorage("opaquePanels") private var local = false
    var wrappedValue: Bool { system || local }
}

enum OBMotion {
    static let press = Animation.easeOut(duration: 0.10)
    static let hover = Animation.easeOut(duration: 0.14)
    static let panel = Animation.smooth(duration: 0.23)
    static let fluid = Animation.snappy(duration: 0.29, extraBounce: 0)

    static func resolve(_ animation: Animation, reduceMotion: Bool) -> Animation? {
        reduceMotion ? nil : animation
    }
}

extension View {
    /// Glass belongs on controls floating over content. Keep reading surfaces opaque.
    func obFloatingSurface(radius: CGFloat = 20) -> some View {
        modifier(OBFloatingSurface(radius: radius))
    }

    func obGroupSurface() -> some View {
        modifier(OBGroupSurface())
    }
}

private struct OBFloatingSurface: ViewModifier {
    let radius: CGFloat
    @OBOpaquePanels private var opaque
    @Environment(\.colorSchemeContrast) private var contrast

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        content
            .background {
                if opaque {
                    shape.fill(Color(nsColor: .controlBackgroundColor))
                } else {
                    Color.clear.glassEffect(.regular, in: shape)
                }
            }
            .overlay {
                if opaque || contrast == .increased {
                    shape.strokeBorder(.primary.opacity(0.42)).allowsHitTesting(false)
                }
            }
    }
}

private struct OBGroupSurface: ViewModifier {
    @Environment(\.colorScheme) private var scheme
    @Environment(\.colorSchemeContrast) private var contrast

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: OBRadius.card, style: .continuous)
        content
            .background(OBColor.surface(scheme), in: shape)
            .overlay {
                shape.strokeBorder(contrast == .increased ? Color.primary.opacity(0.45) : OBColor.border(scheme),
                                   lineWidth: contrast == .increased ? 1 : 0.75)
                    .allowsHitTesting(false)
            }
    }
}

// MARK: - Sidebar Section Metadata

extension SidebarSection {
    var subtitle: String {
        switch self {
        case .general: "Appearance and conversation layout"
        case .notifications: "Alerts and quiet hours"
        case .speech: "Read replies aloud"
        case .usage: "Local activity and tokens"
        case .overview: "Agent status and connected services"
        case .chat: "Chat with Chief or a specialist"
        case .cronInbox: "Tasks, reminders, schedules and run history"
        case .aiAndCalls: "Set up chat, background work and voice calls"
        case .localVoice: "Recognize speech locally on this Mac"
        case .memory: "Local Obsidian Markdown vault and knowledge graph"
        case .skills: "Modular SKILL.md instructions and chat slash commands"
        case .extensions: "Connectors, Social Media, PDF & Word Office, and modular plugins"
        case .telegram: "Manage the agent and personal accounts separately"
        case .agentVM: "Isolated Ubuntu ARM64 Linux sandbox and human takeover"
        case .security: "Choose which actions need your approval"
        }
    }

    var shortcutDigit: KeyEquivalent {
        switch self {
        case .general: "g"
        case .notifications: "n"
        case .speech: "v"
        case .usage: "u"
        case .overview: "1"
        case .chat: "2"
        case .cronInbox: "3"
        case .aiAndCalls: "4"
        case .localVoice: "5"
        case .memory: "6"
        case .skills: "7"
        case .extensions: "8"
        case .telegram: "9"
        case .agentVM: "0"
        case .security: "-"
        }
    }
}

// MARK: - Native symbols and pickers

struct OBIconBadge: View {
    let systemImage: String
    var size: CGFloat = 28
    var iconSize: CGFloat = 13.5
    var tint: Color? = nil
    var isHovered: Bool? = nil

    var body: some View {
        Image(systemName: systemImage)
            .symbolRenderingMode(.hierarchical)
            .font(.system(size: iconSize, weight: .medium))
            .foregroundStyle(tint ?? .accentColor)
            .frame(width: size, height: size)
            .background((tint ?? .accentColor).opacity(isHovered == true ? 0.17 : 0.10),
                        in: .rect(cornerRadius: size * 0.29))
            .accessibilityHidden(true)
    }
}

struct OBSegmentedOption<Value: Hashable>: Identifiable {
    let value: Value
    let title: String
    var icon: String? = nil
    var badge: String? = nil
    var id: Value { value }
    var displayName: String {
        guard let badge, !badge.isEmpty else { return title }
        return "\(title) (\(badge))"
    }
}

/// Both sizes retain native selection, focus, keyboard navigation and VoiceOver semantics.
struct OBSegmentedControl<Selection: Hashable>: View {
    let label: String
    let options: [OBSegmentedOption<Selection>]
    @Binding var selection: Selection
    var compact: Bool = true
    @OBReducedMotion private var reduced

    private var picker: some View {
        Picker(label, selection: $selection) {
            ForEach(options) { option in
                if let icon = option.icon {
                    Label(option.displayName, systemImage: icon).tag(option.value)
                } else {
                    Text(option.displayName).tag(option.value)
                }
            }
        }
        .labelsHidden()
        .controlSize(compact ? .regular : .large)
        .accessibilityLabel(label)
    }

    var body: some View {
        ViewThatFits(in: .horizontal) {
            picker.pickerStyle(.segmented).fixedSize()
            picker.pickerStyle(.menu)
        }
        .animation(reduced ? nil : OBMotion.panel, value: selection)
    }
}

struct OBDropdownOption<Value: Hashable>: Identifiable {
    let value: Value
    let title: String
    var id: Value { value }
}

struct OBDropdownPicker<Selection: Hashable>: View {
    let label: String
    @Binding var selection: Selection
    let options: [OBDropdownOption<Selection>]
    var minWidth: CGFloat? = nil
    var maxWidth: CGFloat? = nil
    var compact: Bool = true

    var body: some View {
        Picker(label, selection: $selection) {
            ForEach(options) { option in
                Text(option.title).tag(option.value)
            }
        }
        .pickerStyle(.menu)
        .labelsHidden()
        .controlSize(compact ? .regular : .large)
        .frame(minWidth: minWidth, maxWidth: maxWidth)
        .accessibilityLabel(label)
    }
}

// MARK: - Clickable Grouped Navigation Row

struct OBNavigationRow: View {
    let icon: String
    let title: String
    var value: String
    var valueColor: Color = .secondary
    var statusDot: Color? = nil
    var isLive: Bool = false
    let action: () -> Void

    @State private var isHovered = false
    @Environment(\.colorScheme) private var scheme
    @OBReducedMotion private var reduceMotion

    var body: some View {
        Button(action: action) {
            HStack(spacing: 12) {
                OBIconBadge(systemImage: icon, size: 28, iconSize: 13.5, isHovered: isHovered)

                Text(title)
                    .font(.body.weight(.medium))
                    .foregroundStyle(.primary)
                    .lineLimit(1)

                Spacer(minLength: 16)

                HStack(spacing: 7) {
                    if let statusDot {
                        OBStatusDot(color: statusDot, isLive: isLive, size: 6)
                    }

                    Text(value)
                        .font(.system(size: 12.5).monospacedDigit())
                        .foregroundStyle(valueColor)
                        .lineLimit(1)
                        .truncationMode(.middle)

                    Image(systemName: "chevron.right").font(.caption.weight(.semibold)).accessibilityHidden(true)
                        .foregroundStyle(.tertiary)
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 11)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(isHovered ? Color.primary.opacity(0.045) : Color.clear, in: .rect(cornerRadius: OBRadius.control))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .animation(OBMotion.resolve(OBMotion.hover, reduceMotion: reduceMotion), value: isHovered)
        .onHover { hovering in
            isHovered = hovering
        }
    }
}

// MARK: - Brand Mark (Clean, Zero Glow Halo)

struct OBBrandMark: View {
    var size: CGFloat = 32
    var radius: CGFloat = 8

    var body: some View {
        Group {
            if let url = Bundle.module.url(forResource: "OpenBotIcon", withExtension: "png"),
               let nsImage = NSImage(contentsOf: url) {
                Image(nsImage: nsImage)
                    .resizable()
                    .interpolation(.high)
                    .aspectRatio(contentMode: .fill)
                    .frame(width: size, height: size)
                    .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: radius, style: .continuous)
                            .strokeBorder(Color.primary.opacity(0.14), lineWidth: 0.75)
                    )
            } else {
                ZStack {
                    RoundedRectangle(cornerRadius: radius, style: .continuous)
                        .fill(Color(white: 0.14))
                    Image(systemName: "sparkles")
                        .font(.system(size: size * 0.44, weight: .semibold))
                        .foregroundStyle(.white)
                }
                .frame(width: size, height: size)
            }
        }
        .accessibilityHidden(true)
    }
}

// MARK: - Page Layout Container

struct OBPageContainer<Content: View>: View {
    var maxWidth: CGFloat = OBSpace.pageMaxWidth
    var pageID: SettingsPane? = nil
    @OBReducedMotion private var reduceMotion
    @ViewBuilder var content: () -> Content
    @Environment(\.appearanceCanvas) private var canvas
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: OBSpace.xl) {
                content()
            }
            .frame(maxWidth: maxWidth, alignment: .leading)
            .frame(maxWidth: .infinity)
            .padding(.horizontal, OBSpace.pagePadding)
            .padding(.top, 20)
            .padding(.bottom, 36)
        }
        .id(pageID)
        .transition(.opacity)
        .animation(reduceMotion ? nil : OBMotion.hover, value: pageID)
        .background(canvas)
        .scrollIndicators(.automatic)
    }
}

// MARK: - Clean Page Header

struct OBPageHeader<Trailing: View>: View {
    let title: String
    let subtitle: String
    var icon: String? = nil
    @ViewBuilder var trailing: () -> Trailing

    init(
        title: String,
        subtitle: String,
        icon: String? = nil,
        @ViewBuilder trailing: @escaping () -> Trailing = { EmptyView() }
    ) {
        self.title = title
        self.subtitle = subtitle
        self.icon = icon
        self.trailing = trailing
    }

    var body: some View {
        HStack(alignment: .center, spacing: 14) {
            if let icon {
                OBIconBadge(systemImage: icon, size: 38, iconSize: 16)
            }

            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(.title2.bold())
                    .accessibilityAddTraits(.isHeader)
                    .foregroundStyle(.primary)

                Text(subtitle)
                    .font(.system(size: 13))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Spacer(minLength: OBSpace.md)

            trailing()
        }
    }
}

// MARK: - Unified Workspace Header (Split-View & Hub Top Bar)

struct OBWorkspaceHeader<Trailing: View>: View {
    let icon: String
    var iconTint: Color? = nil
    let title: String
    var badge: String? = nil
    var badgeTint: Color? = nil
    var subtitle: String? = nil
    @ViewBuilder var trailing: () -> Trailing
    @Environment(\.colorScheme) private var scheme

    init(
        icon: String,
        iconTint: Color? = nil,
        title: String,
        badge: String? = nil,
        badgeTint: Color? = nil,
        subtitle: String? = nil,
        @ViewBuilder trailing: @escaping () -> Trailing = { EmptyView() }
    ) {
        self.icon = icon
        self.iconTint = iconTint
        self.title = title
        self.badge = badge
        self.badgeTint = badgeTint
        self.subtitle = subtitle
        self.trailing = trailing
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.system(size: 19, weight: .semibold)).lineLimit(1)
                    if let badge, !badge.isEmpty {
                        Text(badge).font(.caption).monospacedDigit()
                            .foregroundStyle(badgeTint ?? .secondary).lineLimit(1)
                    }
                }
                .help(subtitle ?? title)
                Spacer(minLength: 4)

                HStack(spacing: 8) {
                    trailing()
                }
                .fixedSize(horizontal: true, vertical: false)
                .layoutPriority(1)
            }
            .padding(.horizontal, 22)
            .frame(height: 62)
            .background(OBColor.canvas(scheme))

            Rectangle()
                .fill(OBColor.border(scheme))
                .frame(height: 1)
        }
    }
}

// MARK: - Inline search

extension FocusedValues {
    @Entry var findInSection: FocusState<Bool>.Binding?
    @Entry var findInSidebar: FocusState<Bool>.Binding?
}

struct OBSearchField: View {
    let placeholder: String
    @Binding var text: String
    @FocusState private var focused: Bool

    var body: some View {
        HStack(spacing: 7) {
            Image(systemName: "magnifyingglass").foregroundStyle(.secondary).accessibilityHidden(true)
            TextField(placeholder, text: $text)
                .textFieldStyle(.plain)
                .focused($focused)
                .onExitCommand {
                    if text.isEmpty { focused = false } else { text = "" }
                }
            if !text.isEmpty {
                Button("Clear search", systemImage: "xmark.circle.fill") {
                    text = ""
                    focused = true
                }
                .buttonStyle(.plain)
                .labelStyle(.iconOnly)
                .foregroundStyle(.secondary)
                .help("Clear search")
            }
        }
        .padding(.horizontal, 10)
        .frame(minHeight: 30)
        .background(.quaternary.opacity(0.6), in: Capsule())
        .focusedSceneValue(\.findInSection, $focused)
        .overlay {
            if focused { Capsule().strokeBorder(.tint, lineWidth: 1.5).allowsHitTesting(false) }
        }
    }
}

private extension EnvironmentValues {
    @Entry var draftDiscardConfirmation: Binding<Bool>?
}

extension View {
    /// Handle Escape at the sheet root, including when a form field has focus.
    func obDraftEditor(hasChanges: Bool, busy: Bool = false) -> some View {
        modifier(OBDraftProtection(hasChanges: hasChanges, busy: busy))
    }
}

private struct OBDraftProtection: ViewModifier {
    let hasChanges: Bool
    let busy: Bool
    @Environment(\.dismiss) private var dismiss
    @State private var confirming = false

    func body(content: Content) -> some View {
        content
            .environment(\.draftDiscardConfirmation, hasChanges ? $confirming : nil)
            .interactiveDismissDisabled(hasChanges || busy)
            .onExitCommand(perform: cancel)
            .confirmationDialog("Discard your changes?", isPresented: $confirming, titleVisibility: .visible) {
                Button("Discard Changes", role: .destructive) { dismiss() }
                Button("Keep Editing", role: .cancel) {}
            }
    }

    private func cancel() {
        guard !busy else { return }
        if hasChanges { confirming = true } else { dismiss() }
    }
}

struct OBDraftCancelButton: View {
    @Environment(\.draftDiscardConfirmation) private var confirming
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        Button("Cancel") {
            if let confirming { confirming.wrappedValue = true } else { dismiss() }
        }
    }
}

// MARK: - Grouped Architectural Section & Card

struct OBSection<Trailing: View, Content: View>: View {
    let title: String
    var footer: String? = nil
    @ViewBuilder var trailing: () -> Trailing
    @ViewBuilder var content: () -> Content
    @Environment(\.colorScheme) private var scheme

    init(
        _ title: String,
        footer: String? = nil,
        @ViewBuilder trailing: @escaping () -> Trailing = { EmptyView() },
        @ViewBuilder content: @escaping () -> Content
    ) {
        self.title = title
        self.footer = footer
        self.trailing = trailing
        self.content = content
    }

    var body: some View {
        VStack(alignment: .leading, spacing: OBSpace.sm) {
            HStack(alignment: .firstTextBaseline, spacing: OBSpace.sm) {
                Text(title)
                    .font(.headline)
                    .accessibilityAddTraits(.isHeader)

                Spacer()

                trailing()
            }
            .padding(.horizontal, 2)

            VStack(alignment: .leading, spacing: 0) {
                content()
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .obGroupSurface()

            if let footer, !footer.isEmpty {
                Text(footer)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .lineSpacing(2)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 4)
                    .padding(.top, 2)
            }
        }
    }
}

/// Hairline divider aligned cleanly inside an `OBSection`.
struct OBDivider: View {
    var inset: CGFloat = 16
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        Rectangle()
            .fill(OBColor.divider(scheme))
            .frame(height: 0.75)
            .padding(.horizontal, inset)
    }
}

/// Clean macOS Settings-style row inside an `OBSection`.
struct OBRow<Control: View>: View {
    let title: String
    var subtitle: String? = nil
    var alignment: VerticalAlignment = .center
    @ViewBuilder var control: () -> Control

    var body: some View {
        HStack(alignment: alignment, spacing: OBSpace.lg) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.body.weight(.medium))
                    .foregroundStyle(.primary)

                if let subtitle, !subtitle.isEmpty {
                    Text(subtitle)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .lineSpacing(1.5)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            Spacer(minLength: OBSpace.xs)

            control()
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
    }
}

/// Form field row with visible label above its control — ensures clarity and alignment.
struct OBFieldGroup<Content: View>: View {
    let label: String
    var badge: String? = nil
    var badgeColor: Color = OBColor.accent
    var helper: String? = nil
    @ViewBuilder var content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Text(label)
                    .font(.callout.weight(.medium))
                    .foregroundStyle(.secondary)

                if let badge {
                    OBTag(text: badge, tint: badgeColor)
                }
            }

            content()

            if let helper, !helper.isEmpty {
                Text(helper)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 11)
    }
}

// MARK: - Calm Status Indicator & Badges (Zero Infinite Pulsing)

struct OBStatusDot: View {
    let color: Color
    var isLive: Bool = false
    var size: CGFloat = 7

    var body: some View {
        ZStack {
            if isLive {
                Circle()
                    .fill(color.opacity(0.22))
                    .frame(width: size + 6, height: size + 6)
            }
            Circle()
                .fill(color)
                .frame(width: size, height: size)
        }
        .frame(width: size + 6, height: size + 6)
        .accessibilityHidden(true)
    }
}

struct OBStatusBadge: View {
    let text: String
    var color: Color = .secondary
    var isLive: Bool = false
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        HStack(spacing: 5) {
            OBStatusDot(color: color, isLive: isLive, size: 6)
            Text(text)
                .font(.caption.weight(.medium))
                .foregroundStyle(.primary)
                .lineLimit(1)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 3.5)
        .background(
            RoundedRectangle(cornerRadius: OBRadius.badge, style: .continuous)
                .fill(OBColor.surfaceSubtle(scheme))
        )
        .overlay(
            RoundedRectangle(cornerRadius: OBRadius.badge, style: .continuous)
                .strokeBorder(OBColor.border(scheme), lineWidth: 1)
        )
    }
}

struct OBTag: View {
    let text: String
    var tint: Color? = nil
    var monospaced: Bool = false
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        Text(text)
            .font(monospaced ? .system(size: 11, weight: .medium, design: .monospaced) : .system(size: 11, weight: .medium))
            .foregroundStyle(tint ?? .secondary)
            .padding(.horizontal, 7)
            .padding(.vertical, 2.5)
            .background(
                RoundedRectangle(cornerRadius: OBRadius.badge, style: .continuous)
                    .fill(tint?.opacity(scheme == .dark ? 0.16 : 0.10) ?? OBColor.surfaceSubtle(scheme))
            )
            .overlay(
                RoundedRectangle(cornerRadius: OBRadius.badge, style: .continuous)
                    .strokeBorder(tint?.opacity(0.24) ?? OBColor.border(scheme), lineWidth: 0.75)
            )
    }
}

/// Compact readiness check item used in Environment / VM readiness strips.
struct OBCheckChip: View {
    let title: String
    let isReady: Bool
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        HStack(spacing: 5) {
            Image(systemName: isReady ? "checkmark.circle.fill" : "circle.dashed")
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(isReady ? OBColor.positive : .secondary)
                .accessibilityHidden(true)

            Text(title)
                .font(.caption.weight(.medium))
                .foregroundStyle(isReady ? .primary : .secondary)
                .lineLimit(1)
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 5)
        .background(
            RoundedRectangle(cornerRadius: OBRadius.badge, style: .continuous)
                .fill(OBColor.surfaceSubtle(scheme))
        )
        .overlay(
            RoundedRectangle(cornerRadius: OBRadius.badge, style: .continuous)
                .strokeBorder(isReady ? OBColor.positive.opacity(0.28) : OBColor.border(scheme), lineWidth: 0.75)
        )
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(title): \(isReady ? "ready" : "not ready")")
    }
}

// MARK: - Inline Notice Banner

enum OBNoticeTone {
    case info
    case positive
    case warning
    case critical

    var color: Color {
        switch self {
        case .info: OBColor.info
        case .positive: OBColor.positive
        case .warning: OBColor.warning
        case .critical: OBColor.critical
        }
    }

    var icon: String {
        switch self {
        case .info: "info.circle.fill"
        case .positive: "checkmark.circle.fill"
        case .warning: "exclamationmark.triangle.fill"
        case .critical: "xmark.octagon.fill"
        }
    }
}

struct OBInlineNotice: View {
    let message: String
    var tone: OBNoticeTone = .info
    var onDismiss: (() -> Void)? = nil
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        HStack(alignment: .top, spacing: 9) {
            Image(systemName: tone.icon)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(tone.color)
                .padding(.top, 1)
                .accessibilityHidden(true)

            Text(message)
                .font(.body)
                .foregroundStyle(.primary)
                .lineSpacing(2)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)

            Spacer(minLength: 8)

            if let onDismiss {
                Button(action: onDismiss) {
                    Image(systemName: "xmark")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .frame(width: 22, height: 22)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Dismiss notice")
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(
            RoundedRectangle(cornerRadius: OBRadius.control, style: .continuous)
                .fill(tone.color.opacity(scheme == .dark ? 0.12 : 0.08))
        )
        .overlay(
            RoundedRectangle(cornerRadius: OBRadius.control, style: .continuous)
                .strokeBorder(tone.color.opacity(scheme == .dark ? 0.28 : 0.22), lineWidth: 1)
        )
    }
}

// MARK: - Interactive Card Button Style (Hover Lift + Instant Press)

struct OBInteractiveCardStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        OBInteractiveCardBody(configuration: configuration)
    }
}

private struct OBInteractiveCardBody: View {
    let configuration: ButtonStyle.Configuration
    @State private var isHovered = false
    @Environment(\.colorScheme) private var scheme
    @OBReducedMotion private var reduceMotion

    var body: some View {
        configuration.label
            .background(
                RoundedRectangle(cornerRadius: OBRadius.card, style: .continuous)
                    .fill(isHovered ? OBColor.surfaceHover(scheme) : OBColor.surface(scheme))
            )
            .overlay(
                RoundedRectangle(cornerRadius: OBRadius.card, style: .continuous)
                    .strokeBorder(isHovered ? OBColor.borderStrong(scheme) : OBColor.border(scheme), lineWidth: 1)
            )
            .offset(y: isHovered && !configuration.isPressed && !reduceMotion ? -1.5 : 0)
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.99 : 1.0)
            .animation(OBMotion.resolve(OBMotion.press, reduceMotion: reduceMotion), value: configuration.isPressed)
            .animation(OBMotion.resolve(OBMotion.hover, reduceMotion: reduceMotion), value: isHovered)
            .onHover { hovering in
                isHovered = hovering
            }
    }
}

// MARK: - Monospaced Console Output Box

struct OBConsoleBox: View {
    let title: String
    let text: String
    var minHeight: CGFloat = 84
    var maxHeight: CGFloat = 180
    @State private var copied = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                Image(systemName: "terminal").accessibilityHidden(true)
                    .foregroundStyle(OBColor.consoleMuted)

                Text(title)
                    .font(.system(size: 11, weight: .medium, design: .monospaced))
                    .foregroundStyle(OBColor.consoleMuted)

                Spacer()

                Button {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(text, forType: .string)
                    copied = true
                    Task {
                        try? await Task.sleep(for: .seconds(1.5))
                        await MainActor.run { copied = false }
                    }
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: copied ? "checkmark" : "doc.on.doc")
                        Text(copied ? "Copied" : "Copy")
                            .font(.system(size: 11, weight: .medium))
                    }
                    .foregroundStyle(copied ? OBColor.positive : OBColor.consoleMuted)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Copy \(title)")
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
            .background(OBColor.consoleHeader)

            Rectangle()
                .fill(OBColor.consoleBorder)
                .frame(height: 1)

            ScrollView {
                Text(text)
                    .font(.system(size: 11.5, design: .monospaced))
                    .foregroundStyle(OBColor.consoleText)
                    .lineSpacing(3)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .textSelection(.enabled)
                    .padding(12)
            }
            .frame(minHeight: minHeight, maxHeight: maxHeight)
        }
        .background(OBColor.consoleBackground)
        .clipShape(RoundedRectangle(cornerRadius: OBRadius.control, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: OBRadius.control, style: .continuous)
                .strokeBorder(OBColor.consoleBorder, lineWidth: 1)
        )
    }
}

// MARK: - Transient feedback

struct OBToastBanner: View {
    let message: String
    let onDismiss: () -> Void

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Image(systemName: "info.circle").foregroundStyle(.secondary).accessibilityHidden(true)
            Text(message)
                .font(.callout.weight(.medium))
                .lineLimit(4)
                .textSelection(.enabled)
                .help(message)
            Button("Dismiss notification", systemImage: "xmark.circle.fill", action: onDismiss)
                .buttonStyle(.plain)
                .labelStyle(.iconOnly)
                .foregroundStyle(.secondary)
                .help("Dismiss notification")
        }
        .padding(.horizontal, 15)
        .padding(.vertical, 11)
        .obFloatingSurface(radius: 18)
        .frame(maxWidth: 460, alignment: .trailing)
        .accessibilityElement(children: .contain)
    }
}
