import AppKit
import OpenBotCore
import SwiftUI

// MARK: - Color Tokens
// Strictly neutral monochrome grounds + one precision cobalt accent (matching OpenBot's orb)
// + semantic status tones only where status carries meaning. Zero violet/lavender anywhere.

enum OBColor {
    /// Single brand accent derived from the OpenBot icon orb.
    static let accent = Color(red: 0.04, green: 0.52, blue: 1.00)

    /// Semantic status tones — used strictly for real operational states.
    static let positive = Color(red: 0.14, green: 0.69, blue: 0.42)
    static let warning = Color(red: 0.86, green: 0.55, blue: 0.12)
    static let critical = Color(red: 0.86, green: 0.24, blue: 0.26)
    static let info = Color(red: 0.16, green: 0.52, blue: 0.92)

    // MARK: Adaptive Neutral Grounds (Light & Dark)

    /// Primary window canvas — deep, calm, distraction-free.
    static func canvas(_ scheme: ColorScheme) -> Color {
        scheme == .dark
            ? Color(red: 0.055, green: 0.059, blue: 0.068)
            : Color(red: 0.962, green: 0.965, blue: 0.972)
    }

    /// Elevated card surface — clean contrast step above canvas.
    static func surface(_ scheme: ColorScheme) -> Color {
        scheme == .dark
            ? Color(red: 0.095, green: 0.100, blue: 0.114)
            : Color.white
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
    static let hero: CGFloat = 14
    static let card: CGFloat = 12
    static let control: CGFloat = 8
    static let badge: CGFloat = 6
}

// MARK: - Motion Tokens (Emil Kowalski + Apple Fluid Interfaces)

enum OBMotion {
    /// Instant tactile response on pointer-down (100ms ease-out).
    static let press = Animation.timingCurve(0.23, 1, 0.32, 1, duration: 0.10)
    /// Crisp hover color/border transition (140ms ease).
    static let hover = Animation.easeOut(duration: 0.14)
    /// Purposeful UI disclosure / panel transition (200ms strong ease-out).
    static let panel = Animation.timingCurve(0.23, 1, 0.32, 1, duration: 0.20)
    /// Critically damped spring (damping 1.0, response 0.32) for floating banners/sheets.
    static let fluid = Animation.spring(response: 0.32, dampingFraction: 1.0)
    /// Gentle fallback when Reduce Motion is enabled.
    static let reduced = Animation.easeOut(duration: 0.15)

    static func resolve(_ animation: Animation, reduceMotion: Bool) -> Animation {
        reduceMotion ? reduced : animation
    }
}

// MARK: - Sidebar Section Metadata

extension SidebarSection {
    var subtitle: String {
        switch self {
        case .overview: "System status, agent controls, and workspace overview"
        case .chat: "Direct in-app conversation with independent context, live thinking, tools, and subagents"
        case .cronInbox: "Background proactive runs, interactive chat continuation, and Task Ledger"
        case .aiAndCalls: "Language models, decision routing, and realtime voice calls"
        case .localVoice: "Offline Apple Silicon MLX speech recognition"
        case .memory: "Local Obsidian Markdown vault and knowledge graph"
        case .skills: "Modular SKILL.md instructions and chat slash commands"
        case .extensions: "Connectors, Social Media, PDF & Word Office, and modular plugins"
        case .telegram: "MTProto agent account, context plugin, and live daemon"
        case .agentVM: "Isolated Ubuntu ARM64 Linux sandbox and human takeover"
        case .security: "Built-in command risk guard, permissions, and audit trail"
        }
    }

    var shortcutDigit: KeyEquivalent {
        switch self {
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

// MARK: - Crisp Icon Badge (Monochrome Rounded Tile + ItsHover Vector Icons)

struct OBIconBadge: View {
    let icon: OBIcon?
    let systemImage: String
    var size: CGFloat = 28
    var iconSize: CGFloat = 13
    var tint: Color? = nil
    var isSelected: Bool = false
    var isHovered: Bool? = nil
    @Environment(\.colorScheme) private var scheme

    init(
        icon: OBIcon,
        size: CGFloat = 28,
        iconSize: CGFloat = 14,
        tint: Color? = nil,
        isSelected: Bool = false,
        isHovered: Bool? = nil
    ) {
        self.icon = icon
        self.systemImage = ""
        self.size = size
        self.iconSize = iconSize
        self.tint = tint
        self.isSelected = isSelected
        self.isHovered = isHovered
    }

    init(
        systemImage: String,
        size: CGFloat = 28,
        iconSize: CGFloat = 13.5,
        tint: Color? = nil,
        isSelected: Bool = false,
        isHovered: Bool? = nil
    ) {
        self.icon = OBIcon.from(systemImage: systemImage)
        self.systemImage = systemImage
        self.size = size
        self.iconSize = iconSize
        self.tint = tint
        self.isSelected = isSelected
        self.isHovered = isHovered
    }

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: size * 0.27, style: .continuous)
                .fill(backgroundColor)
                .overlay(
                    RoundedRectangle(cornerRadius: size * 0.27, style: .continuous)
                        .strokeBorder(borderColor, lineWidth: 0.75)
                )

            if let icon {
                OBIconView(icon: icon, size: iconSize + 1, isHovered: isHovered)
                    .foregroundStyle(foregroundColor)
            } else {
                Image(systemName: systemImage)
                    .font(.system(size: iconSize, weight: .medium))
                    .foregroundStyle(foregroundColor)
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }

    private var backgroundColor: Color {
        if let tint {
            return tint.opacity(scheme == .dark ? 0.18 : 0.12)
        }
        if isSelected {
            return scheme == .dark ? Color.white.opacity(0.14) : Color.black.opacity(0.08)
        }
        return scheme == .dark ? Color.white.opacity(0.075) : Color.black.opacity(0.05)
    }

    private var borderColor: Color {
        if let tint {
            return tint.opacity(0.24)
        }
        return scheme == .dark ? Color.white.opacity(0.08) : Color.black.opacity(0.07)
    }

    private var foregroundColor: Color {
        if let tint {
            return tint
        }
        return isSelected ? .primary : .primary.opacity(0.86)
    }
}

// MARK: - AAA Segmented Control (Fluid Sliding Pill, Zero Clipping)

struct OBSegmentedOption<Value: Hashable>: Identifiable {
    let value: Value
    let title: String
    var icon: OBIcon? = nil
    var badge: String? = nil

    var id: Value { value }
}

struct OBSegmentedControl<Selection: Hashable>: View {
    let options: [OBSegmentedOption<Selection>]
    @Binding var selection: Selection
    var compact: Bool = true

    @Namespace private var pillNamespace
    @State private var hoveredValue: Selection? = nil
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: 2) {
            ForEach(options) { option in
                let isSelected = selection == option.value
                let isHovered = hoveredValue == option.value

                Button {
                    withAnimation(
                        reduceMotion
                            ? OBMotion.reduced
                            : .spring(response: 0.24, dampingFraction: 0.86)
                    ) {
                        selection = option.value
                    }
                } label: {
                    HStack(spacing: 5) {
                        if let icon = option.icon {
                            OBIconView(icon: icon, size: compact ? 12 : 13, isHovered: isHovered)
                                .foregroundStyle(isSelected ? .primary : .secondary)
                        }

                        Text(option.title)
                            .font(.system(size: compact ? 12 : 12.5, weight: isSelected ? .semibold : .medium))
                            .foregroundStyle(isSelected ? Color.primary : Color.secondary)
                            .lineLimit(1)
                            .fixedSize(horizontal: true, vertical: false)

                        if let badge = option.badge, !badge.isEmpty {
                            Text(badge)
                                .font(.system(size: 10.5, weight: .semibold).monospacedDigit())
                                .foregroundStyle(isSelected ? Color.primary.opacity(0.85) : Color.secondary)
                                .padding(.horizontal, 5)
                                .padding(.vertical, 1)
                                .background(
                                    Capsule()
                                        .fill(
                                            isSelected
                                                ? (scheme == .dark ? Color.white.opacity(0.14) : Color.black.opacity(0.08))
                                                : (scheme == .dark ? Color.white.opacity(0.07) : Color.black.opacity(0.05))
                                        )
                                )
                                .fixedSize(horizontal: true, vertical: false)
                        }
                    }
                    .padding(.horizontal, compact ? 10 : 12)
                    .frame(height: compact ? 26 : 30)
                    .background {
                        if isSelected {
                            RoundedRectangle(cornerRadius: OBRadius.badge, style: .continuous)
                                .fill(scheme == .dark ? Color.white.opacity(0.13) : Color.white)
                                .overlay(
                                    RoundedRectangle(cornerRadius: OBRadius.badge, style: .continuous)
                                        .strokeBorder(
                                            scheme == .dark ? Color.white.opacity(0.12) : Color.black.opacity(0.08),
                                            lineWidth: 0.75
                                        )
                                )
                                .shadow(
                                    color: Color.black.opacity(scheme == .dark ? 0.22 : 0.06),
                                    radius: 2,
                                    y: 1
                                )
                                .matchedGeometryEffect(id: "ob-seg-pill", in: pillNamespace)
                        } else if isHovered {
                            RoundedRectangle(cornerRadius: OBRadius.badge, style: .continuous)
                                .fill(scheme == .dark ? Color.white.opacity(0.05) : Color.black.opacity(0.035))
                        }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .onHover { hovering in
                    hoveredValue = hovering ? option.value : (hoveredValue == option.value ? nil : hoveredValue)
                }
            }
        }
        .padding(3)
        .background(
            RoundedRectangle(cornerRadius: OBRadius.control, style: .continuous)
                .fill(scheme == .dark ? Color.white.opacity(0.045) : Color.black.opacity(0.045))
        )
        .overlay(
            RoundedRectangle(cornerRadius: OBRadius.control, style: .continuous)
                .strokeBorder(OBColor.border(scheme), lineWidth: 0.75)
        )
        .fixedSize(horizontal: true, vertical: false)
    }
}

// MARK: - AAA Monochrome Dropdown Picker (Replaces Clunky Blue Native PopUp Buttons)

struct OBDropdownOption<Value: Hashable>: Identifiable {
    let value: Value
    let title: String
    var id: Value { value }
}

struct OBDropdownPicker<Selection: Hashable>: View {
    @Binding var selection: Selection
    let options: [OBDropdownOption<Selection>]
    var minWidth: CGFloat? = nil
    var maxWidth: CGFloat? = nil
    var compact: Bool = true

    @State private var isHovered = false
    @Environment(\.colorScheme) private var scheme
    @Environment(\.isEnabled) private var isEnabled

    private var selectedTitle: String {
        options.first(where: { $0.value == selection })?.title ?? ""
    }

    var body: some View {
        Menu {
            ForEach(options) { option in
                Button {
                    selection = option.value
                } label: {
                    if option.value == selection {
                        Label(option.title, systemImage: "checkmark")
                    } else {
                        Text(option.title)
                    }
                }
            }
        } label: {
            HStack(spacing: 8) {
                Text(selectedTitle)
                    .font(.system(size: compact ? 12 : 12.5, weight: .medium))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                    .truncationMode(.tail)

                Spacer(minLength: 4)

                OBIconView(icon: .chevronDown, size: 12, isHovered: isHovered)
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 10)
            .frame(minWidth: minWidth, maxWidth: maxWidth, minHeight: compact ? 28 : 32)
            .background(
                RoundedRectangle(cornerRadius: OBRadius.control, style: .continuous)
                    .fill(isHovered ? OBColor.surfaceHover(scheme) : OBColor.surfaceSubtle(scheme))
            )
            .overlay(
                RoundedRectangle(cornerRadius: OBRadius.control, style: .continuous)
                    .strokeBorder(isHovered ? OBColor.borderStrong(scheme) : OBColor.border(scheme), lineWidth: 1)
            )
            .contentShape(Rectangle())
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .opacity(isEnabled ? 1.0 : 0.45)
        .onHover { hovering in
            isHovered = hovering
        }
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
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Button(action: action) {
            HStack(spacing: 12) {
                OBIconBadge(systemImage: icon, size: 28, iconSize: 13.5, isHovered: isHovered)

                Text(title)
                    .font(.system(size: 13.5, weight: .medium))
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

                    OBIconView(icon: .chevronRight, size: 12, isHovered: isHovered)
                        .foregroundStyle(.tertiary)
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 11)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(isHovered ? OBColor.surfaceHover(scheme) : Color.clear)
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
    @ViewBuilder var content: () -> Content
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
        .background(OBColor.canvas(scheme))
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
                    .font(.system(size: 21, weight: .semibold))
                    .tracking(-0.35)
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
                OBIconBadge(systemImage: icon, size: 30, iconSize: 13.5, tint: iconTint)

                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 7) {
                        Text(title)
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                            .truncationMode(.tail)

                        if let badge, !badge.isEmpty {
                            OBTag(text: badge, tint: badgeTint, monospaced: true)
                                .fixedSize(horizontal: true, vertical: false)
                        }
                    }

                    if let subtitle, !subtitle.isEmpty {
                        Text(subtitle)
                            .font(.system(size: 11.5))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                }
                .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
                .layoutPriority(0)

                HStack(spacing: 8) {
                    trailing()
                }
                .fixedSize(horizontal: true, vertical: false)
                .layoutPriority(1)
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 10)
            .background(OBColor.surface(scheme))

            Rectangle()
                .fill(OBColor.border(scheme))
                .frame(height: 1)
        }
    }
}

// MARK: - Unified Search Field

struct OBSearchField: View {
    let placeholder: String
    @Binding var text: String
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        HStack(spacing: 7) {
            OBIconView(icon: .search, size: 13)
                .foregroundStyle(.secondary)

            TextField(placeholder, text: $text)
                .textFieldStyle(.plain)
                .font(.system(size: 12.5))

            if !text.isEmpty {
                Button {
                    text = ""
                } label: {
                    OBIconView(icon: .close, size: 12)
                        .foregroundStyle(.secondary)
                        .frame(width: 18, height: 18)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Clear search")
            }
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 6.5)
        .background(
            RoundedRectangle(cornerRadius: OBRadius.control, style: .continuous)
                .fill(OBColor.surfaceSubtle(scheme))
        )
        .overlay(
            RoundedRectangle(cornerRadius: OBRadius.control, style: .continuous)
                .strokeBorder(OBColor.border(scheme), lineWidth: 0.75)
        )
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
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .textCase(.uppercase)
                    .tracking(0.5)

                Spacer()

                trailing()
            }
            .padding(.horizontal, 2)

            VStack(alignment: .leading, spacing: 0) {
                content()
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: OBRadius.card, style: .continuous)
                    .fill(OBColor.surface(scheme))
            )
            .overlay(
                RoundedRectangle(cornerRadius: OBRadius.card, style: .continuous)
                    .strokeBorder(OBColor.border(scheme), lineWidth: 1)
            )

            if let footer, !footer.isEmpty {
                Text(footer)
                    .font(.system(size: 11.5))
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
            .frame(height: 1)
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
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(.primary)

                if let subtitle, !subtitle.isEmpty {
                    Text(subtitle)
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                        .lineSpacing(1.5)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            Spacer(minLength: OBSpace.md)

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
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.secondary)

                if let badge {
                    OBTag(text: badge, tint: badgeColor)
                }
            }

            content()

            if let helper, !helper.isEmpty {
                Text(helper)
                    .font(.system(size: 11.5))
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
                .font(.system(size: 11.5, weight: .medium))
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
                .font(.system(size: 11.5, weight: .medium))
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
                .font(.system(size: 12.5))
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

// MARK: - Tactile Precision Button Styles
// Instant pointer-down response (Apple Fluid Interfaces §1, Kowalski §5),
// hover state clarity, zero glass-on-content stacking.

enum OBButtonVariant {
    case primary
    case secondary
    case destructive
}

struct OBButtonStyle: ButtonStyle {
    var variant: OBButtonVariant = .secondary
    var compact: Bool = false

    func makeBody(configuration: Configuration) -> some View {
        OBButtonBody(configuration: configuration, variant: variant, compact: compact)
    }
}

private struct OBButtonBody: View {
    let configuration: ButtonStyle.Configuration
    let variant: OBButtonVariant
    let compact: Bool

    @State private var isHovered = false
    @Environment(\.colorScheme) private var scheme
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        configuration.label
            .font(.system(size: compact ? 12 : 12.5, weight: .medium))
            .lineLimit(1)
            .fixedSize(horizontal: true, vertical: false)
            .foregroundStyle(foregroundColor)
            .padding(.horizontal, compact ? 11 : 14)
            .frame(minHeight: compact ? 28 : 32)
            .background(
                RoundedRectangle(cornerRadius: OBRadius.control, style: .continuous)
                    .fill(backgroundColor)
            )
            .overlay(
                RoundedRectangle(cornerRadius: OBRadius.control, style: .continuous)
                    .strokeBorder(borderColor, lineWidth: 1)
            )
            .opacity(isEnabled ? 1.0 : 0.45)
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.98 : 1.0)
            .animation(OBMotion.resolve(OBMotion.press, reduceMotion: reduceMotion), value: configuration.isPressed)
            .animation(OBMotion.resolve(OBMotion.hover, reduceMotion: reduceMotion), value: isHovered)
            .onHover { hovering in
                isHovered = hovering
            }
    }

    private var foregroundColor: Color {
        switch variant {
        case .primary:
            return .white
        case .secondary:
            return .primary
        case .destructive:
            return OBColor.critical
        }
    }

    private var backgroundColor: Color {
        switch variant {
        case .primary:
            if configuration.isPressed { return OBColor.accent.opacity(0.84) }
            if isHovered { return OBColor.accent.opacity(0.92) }
            return OBColor.accent
        case .secondary:
            if configuration.isPressed {
                return scheme == .dark ? Color.white.opacity(0.11) : Color.black.opacity(0.08)
            }
            if isHovered {
                return scheme == .dark ? Color.white.opacity(0.08) : Color.black.opacity(0.045)
            }
            return scheme == .dark ? Color.white.opacity(0.05) : Color.black.opacity(0.025)
        case .destructive:
            if configuration.isPressed { return OBColor.critical.opacity(0.18) }
            if isHovered { return OBColor.critical.opacity(0.13) }
            return OBColor.critical.opacity(0.08)
        }
    }

    private var borderColor: Color {
        switch variant {
        case .primary:
            return Color.white.opacity(0.16)
        case .secondary:
            return isHovered ? OBColor.borderStrong(scheme) : OBColor.border(scheme)
        case .destructive:
            return OBColor.critical.opacity(isHovered ? 0.42 : 0.28)
        }
    }
}

extension ButtonStyle where Self == OBButtonStyle {
    static var obPrimary: OBButtonStyle { OBButtonStyle(variant: .primary) }
    static var obSecondary: OBButtonStyle { OBButtonStyle(variant: .secondary) }
    static var obDestructive: OBButtonStyle { OBButtonStyle(variant: .destructive) }
    static func obPrimary(compact: Bool) -> OBButtonStyle { OBButtonStyle(variant: .primary, compact: compact) }
    static func obSecondary(compact: Bool) -> OBButtonStyle { OBButtonStyle(variant: .secondary, compact: compact) }
    static func obDestructive(compact: Bool) -> OBButtonStyle { OBButtonStyle(variant: .destructive, compact: compact) }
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
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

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
                OBIconView(icon: .terminal, size: 12.5)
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
                        OBIconView(icon: copied ? .check : .copy, size: 11.5)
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

// MARK: - Floating Toast Banner

struct OBToastBanner: View {
    let message: String
    let onDismiss: () -> Void
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        HStack(spacing: 10) {
            OBIconView(icon: .checked, size: 14)
                .foregroundStyle(OBColor.positive)

            Text(message)
                .font(.system(size: 12.5, weight: .medium))
                .foregroundStyle(.primary)
                .lineLimit(2)

            Button(action: onDismiss) {
                OBIconView(icon: .close, size: 11.5)
                    .foregroundStyle(.secondary)
                    .frame(width: 22, height: 22)
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Dismiss notification")
        }
        .padding(.leading, 13)
        .padding(.trailing, 8)
        .padding(.vertical, 9)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: OBRadius.card, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: OBRadius.card, style: .continuous)
                .strokeBorder(OBColor.borderStrong(scheme), lineWidth: 1)
        )
        .shadow(color: .black.opacity(scheme == .dark ? 0.36 : 0.12), radius: 14, y: 6)
    }
}
