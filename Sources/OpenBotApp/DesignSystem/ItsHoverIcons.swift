import SwiftUI

// MARK: - ItsHover Vector Icon System (https://www.itshover.com/icons)
// Authentic minimalist vector icons sourced from itshover/itshover with
// motion-first SwiftUI hover micro-animations that respect Reduce Motion.

enum OBIconHoverStyle: Sendable {
    case bounce
    case pop
    case spin
    case spinBack
    case tilt
    case wiggle
    case nudgeRight
    case nudgeDown
    case fly
    case pulseScale
}

enum OBIcon: String, CaseIterable, Hashable, Sendable {

    case home
    case dashboard
    case activity
    case cpu
    case voice
    case brainCircuit
    case sparkles
    case plugConnected
    case telegram
    case terminal
    case shieldCheck
    case search
    case refresh
    case check
    case checked
    case save
    case close
    case chevronRight
    case chevronDown
    case copy
    case externalLink
    case fileText
    case user
    case play
    case focus
    case target
    case expand
    case gear
    case sliders
    case trash
    case info
    case alert
    case globe
    case link
    case lock
    case send
    case clock
    case phone
    case book
    case youtube
    case instagram
    case twitterX
    case threads
    case filter
    case dotsHorizontal

    // Static paths adapted from itshover/itshover (cffa237), Apache-2.0.
    case pen, download, upload, users, userPlus, sidebar, list, message, muted, moon, cloud, code, arrowUp, arrowDown, camera, chart, bell, bellOff, gauge

    case mail, hash, radio, layers, eyeOff, userCheck

    // Convenience primitives not in the fetched set (clean 24x24 minimalist strokes)
    case plus
    case minus
    case folder, folderPlus, bolt, mic, flag, pin, power, shuffle, screen, archive, calendar
    case stop, pause

    var hoverStyle: OBIconHoverStyle {
        switch self {

        case .home: return .bounce
        case .dashboard: return .pop
        case .activity: return .spinBack
        case .cpu: return .pulseScale
        case .voice: return .nudgeRight
        case .brainCircuit: return .pulseScale
        case .sparkles: return .wiggle
        case .plugConnected: return .tilt
        case .telegram: return .fly
        case .terminal: return .nudgeRight
        case .shieldCheck: return .pop
        case .search: return .tilt
        case .refresh: return .spin
        case .check: return .pop
        case .checked: return .pop
        case .save: return .bounce
        case .close: return .tilt
        case .chevronRight: return .nudgeRight
        case .chevronDown: return .nudgeDown
        case .copy: return .bounce
        case .externalLink: return .fly
        case .fileText: return .bounce
        case .user: return .bounce
        case .play: return .nudgeRight
        case .focus: return .pulseScale
        case .target: return .pulseScale
        case .expand: return .pulseScale
        case .gear: return .spin
        case .sliders: return .nudgeRight
        case .trash: return .wiggle
        case .info: return .pop
        case .alert: return .wiggle
        case .globe: return .tilt
        case .link: return .tilt
        case .lock: return .wiggle
        case .send: return .fly
        case .clock: return .tilt
        case .phone: return .wiggle
        case .book: return .bounce
        case .youtube: return .pop
        case .instagram: return .pop
        case .twitterX: return .pop
        case .threads: return .pop
        case .filter: return .nudgeDown
        case .dotsHorizontal: return .pulseScale
        case .pen, .download, .upload, .users, .userPlus, .sidebar, .list, .message, .muted, .moon, .cloud, .code, .arrowUp, .arrowDown, .camera, .chart, .bell, .bellOff, .gauge, .pause: return .pop
        case .mail, .hash, .radio, .layers, .eyeOff, .userCheck, .folder, .folderPlus, .bolt, .mic, .flag, .pin, .power, .shuffle, .screen, .archive, .calendar: return .pop
        case .plus: return .spin
        case .minus: return .pulseScale
        case .stop: return .pop
        }
    }

    /// Maps legacy SF Symbol names to authentic ItsHover icons so existing views upgrade seamlessly.
    static func from(systemImage: String) -> OBIcon? {
        switch systemImage {
        case "house.fill", "house": return .home
        case "tray.and.arrow.down.fill", "tray.and.arrow.down", "clock.arrow.circlepath": return .activity
        case "cpu", "cpu.fill": return .cpu
        case "waveform.path", "waveform", "waveform.circle", "speaker.wave.2", "speaker.wave.2.fill": return .voice
        case "brain.head.profile", "brain": return .brainCircuit
        case "wand.and.stars", "sparkles": return .sparkles
        case "puzzlepiece.extension.fill", "puzzlepiece.extension": return .plugConnected
        case "paperplane.fill", "paperplane": return .telegram
        case "terminal", "terminal.fill": return .terminal
        case "shield.lefthalf.filled", "shield.checkered", "checkmark.shield", "checkmark.shield.fill", "shield": return .shieldCheck
        case "magnifyingglass": return .search
        case "arrow.clockwise", "arrow.triangle.2.circlepath": return .refresh
        case "checkmark": return .check
        case "checkmark.circle.fill", "checkmark.circle": return .checked
        case "xmark", "xmark.circle.fill": return .close
        case "chevron.right": return .chevronRight
        case "chevron.down": return .chevronDown
        case "doc.on.doc": return .copy
        case "arrow.up.right.square": return .externalLink
        case "doc.text", "doc.richtext", "note.text": return .fileText
        case "person.text.rectangle", "person", "person.fill": return .user
        case "play.fill", "play": return .play
        case "stop.fill", "stop": return .stop
        case "scope": return .focus
        case "target": return .target
        case "gearshape", "gearshape.fill": return .gear
        case "slider.horizontal.3": return .sliders
        case "trash", "trash.fill": return .trash
        case "info.circle.fill", "info.circle": return .info
        case "exclamationmark.triangle.fill", "exclamationmark.triangle": return .alert
        case "globe", "network": return .globe
        case "link": return .link
        case "lock", "lock.fill": return .lock
        case "phone", "phone.fill", "phone.arrow.up.right": return .phone
        case "book", "book.fill": return .book
        case "ellipsis": return .dotsHorizontal
        case "plus": return .plus
        case "minus": return .minus
        case "line.3.horizontal.decrease.circle", "line.3.horizontal.decrease": return .filter
        case "square.grid.2x2", "square.grid.2x2.fill": return .dashboard
        case "pencil", "square.and.pencil": return .pen
        case "square.and.arrow.down", "arrow.down.circle", "arrow.down.circle.fill": return .download
        case "square.and.arrow.up": return .upload
        case "person.2", "person.2.fill": return .users
        case "person.crop.circle.badge.plus": return .userPlus
        case "sidebar.left", "sidebar.right", "rectangle.split.2x1": return .sidebar
        case "list.bullet", "checklist": return .list
        case "bubble.left.and.bubble.right", "bubble.left.and.text.bubble.right.fill", "bubble.left.fill", "bubble.left": return .message
        case "speaker.slash": return .muted
        case "moon": return .moon
        case "cloud": return .cloud
        case "chevron.left.forwardslash.chevron.right": return .code
        case "arrow.up", "arrow.up.circle.fill": return .arrowUp
        case "arrow.down": return .arrowDown
        case "photo", "photo.on.rectangle", "photo.badge.plus": return .camera
        case "chart.bar": return .chart
        case "bell", "bell.fill": return .bell
        case "bell.slash": return .bellOff
        case "gauge.with.dots.needle.50percent": return .gauge
        case "clock": return .clock
        case "pause.circle", "pause.fill": return .pause
        case "stop.circle.fill": return .stop
        case "ellipsis.circle": return .dotsHorizontal
        case "safari": return .globe
        case "xmark.circle": return .close
        case "plus.circle.fill": return .plus
        case "person.crop.circle": return .user
        case "arrow.up.right", "macwindow.badge.plus": return .externalLink
        case "exclamationmark.circle", "exclamationmark.circle.fill": return .alert
        case "doc.on.clipboard", "doc.plaintext": return .fileText
        case "doc.text.magnifyingglass": return .search
        case "chevron.left": return .chevronRight
        case "chevron.up": return .chevronDown
        case "play.rectangle.on.rectangle": return .play
        case "macwindow.on.rectangle": return .expand
        case "calendar": return .calendar
        case "envelope", "at.circle.fill": return .mail
        case "number": return .hash
        case "antenna.radiowaves.left.and.right": return .radio
        case "film.stack", "shippingbox", "tray.full": return .layers
        case "eye.slash": return .eyeOff
        case "person.crop.circle.badge.checkmark": return .userCheck
        case "desktopcomputer", "desktopcomputer.and.macbook": return .screen
        case "folder": return .folder
        case "folder.badge.plus": return .folderPlus
        case "mic.fill", "waveform.badge.mic": return .mic
        case "pin.fill": return .pin
        case "power.circle": return .power
        case "shuffle": return .shuffle
        case "bolt", "bolt.circle": return .bolt
        case "flag.fill": return .flag
        case "archivebox": return .archive
        case "arrow.up.left.and.arrow.down.right": return .expand
        case "text.magnifyingglass", "magnifyingglass.circle": return .search
        case "text.bubble", "text.bubble.fill": return .message
        case "play.rectangle.fill", "music.note.tv": return .play
        case "paperplane.circle": return .telegram
        case "cloud.fill": return .cloud
        case "slash.circle", "wrench.and.screwdriver": return .terminal
        case "flowchart", "arrow.triangle.branch": return .brainCircuit
        case "clock.badge.exclamationmark": return .clock
        case "person.badge.shield.checkmark": return .shieldCheck
        case "person.crop.circle.badge.exclamationmark": return .alert
        case "moon.zzz": return .moon
        default: return nil
        }
    }

    var spec: OBIconSpec {
        switch self {

        case .home:
            return OBIconSpec(viewBoxWidth: 24.0, viewBoxHeight: 24.0, paths: ["M5 12l-2 0l9 -9l9 9l-2 0", "M5 12v7a2 2 0 0 0 2 2h10a2 2 0 0 0 2 -2v-7", "M9 21v-6a2 2 0 0 1 2 -2h2a2 2 0 0 1 2 2v6"], circles: [], rects: [], lines: [])
        case .dashboard:
            return OBIconSpec(viewBoxWidth: 24.0, viewBoxHeight: 24.0, paths: [], circles: [], rects: [(3.0, 3.0, 7.0, 9.0, 1.0), (14.0, 3.0, 7.0, 5.0, 1.0), (14.0, 12.0, 7.0, 9.0, 1.0), (3.0, 16.0, 7.0, 5.0, 1.0)], lines: [])
        case .activity:
            return OBIconSpec(viewBoxWidth: 24.0, viewBoxHeight: 24.0, paths: ["M12 8l0 4l2 2", "M3.05 11a9 9 0 1 1 .5 4m-.5 5v-5h5"], circles: [], rects: [], lines: [])
        case .cpu:
            return OBIconSpec(viewBoxWidth: 24.0, viewBoxHeight: 24.0, paths: ["M12 20v2", "M12 2v2", "M17 20v2", "M17 2v2", "M2 12h2", "M2 17h2", "M2 7h2", "M20 12h2", "M20 17h2", "M20 7h2", "M7 20v2", "M7 2v2"], circles: [], rects: [(4.0, 4.0, 16.0, 16.0, 2.0), (8.0, 8.0, 8.0, 8.0, 1.0)], lines: [])
        case .voice:
            return OBIconSpec(viewBoxWidth: 24.0, viewBoxHeight: 24.0, paths: ["M11 4.702a.705.705 0 0 0-1.203-.498L6.413 7.587A1.4 1.4 0 0 1 5.416 8H3a1 1 0 0 0-1 1v6a1 1 0 0 0 1 1h2.416a1.4 1.4 0 0 1 .997.413l3.383 3.384A.705.705 0 0 0 11 19.298z", "M16 9a5 5 0 0 1 0 6", "M19.364 18.364a9 9 0 0 0 0-12.728"], circles: [], rects: [], lines: [])
        case .brainCircuit:
            return OBIconSpec(viewBoxWidth: 24.0, viewBoxHeight: 24.0, paths: ["M12 5a3 3 0 1 0-5.997.125 4 4 0 0 0-2.526 5.77 4 4 0 0 0 .556 6.588A4 4 0 1 0 12 18Z", "M9 13a4.5 4.5 0 0 0 3-4", "M6.003 5.125A3 3 0 0 0 6.401 6.5", "M3.477 10.896a4 4 0 0 1 .585-.396", "M6 18a4 4 0 0 1-1.967-.516", "M12 13h4", "M12 18h6a2 2 0 0 1 2 2v1", "M12 8h8", "M16 8V5a2 2 0 0 1 2-2"], circles: [(16.0, 13.0, 0.5), (18.0, 3.0, 0.5), (20.0, 21.0, 0.5), (20.0, 8.0, 0.5)], rects: [], lines: [])
        case .sparkles:
            return OBIconSpec(viewBoxWidth: 24.0, viewBoxHeight: 24.0, paths: ["M16 18a2 2 0 0 1 2 2a2 2 0 0 1 2 -2a2 2 0 0 1 -2 -2a2 2 0 0 1 -2 2z", "M16 6a2 2 0 0 1 2 2a2 2 0 0 1 2 -2a2 2 0 0 1 -2 -2a2 2 0 0 1 -2 2z", "M9 18a6 6 0 0 1 6 -6a6 6 0 0 1 -6 -6a6 6 0 0 1 -6 6a6 6 0 0 1 6 6z"], circles: [], rects: [], lines: [])
        case .plugConnected:
            return OBIconSpec(viewBoxWidth: 24.0, viewBoxHeight: 24.0, paths: ["M20 16l-4 4", "M7 12l5 5l-1.5 1.5a3.536 3.536 0 1 1 -5 -5l1.5 -1.5z", "M17 12l-5 -5l1.5 -1.5a3.536 3.536 0 1 1 5 5l-1.5 1.5z", "M3 21l2.5 -2.5", "M18.5 5.5l2.5 -2.5", "M10 11l-2 2", "M13 14l-2 2", "M16 16l4 4"], circles: [], rects: [], lines: [])
        case .telegram:
            return OBIconSpec(viewBoxWidth: 24.0, viewBoxHeight: 24.0, paths: ["M15 10l-4 4l6 6l4 -16l-18 7l4 2l2 6l3 -4"], circles: [], rects: [], lines: [])
        case .terminal:
            return OBIconSpec(viewBoxWidth: 24.0, viewBoxHeight: 24.0, paths: ["M5 7l5 5l-5 5", "M12 19l7 0"], circles: [], rects: [], lines: [])
        case .shieldCheck:
            return OBIconSpec(viewBoxWidth: 24.0, viewBoxHeight: 24.0, paths: ["M11.46 20.846a12 12 0 0 1 -7.96 -14.846a12 12 0 0 0 8.5 -3a12 12 0 0 0 8.5 3a12 12 0 0 1 -.09 7.06", "M15 19l2 2l4 -4"], circles: [], rects: [], lines: [])
        case .search:
            return OBIconSpec(viewBoxWidth: 32.0, viewBoxHeight: 32.0, paths: ["m21.393,18.565l7.021,7.021c.781.781.781,2.047,0,2.828h0c-.781.781-2.047.781-2.828,0l-7.021-7.021"], circles: [(13.0, 13.0, 10.0)], rects: [], lines: [])
        case .refresh:
            return OBIconSpec(viewBoxWidth: 24.0, viewBoxHeight: 24.0, paths: ["M20 11a8.1 8.1 0 0 0 -15.5 -2m-.5 -4v4h4", "M4 13a8.1 8.1 0 0 0 15.5 2m.5 4v-4h-4"], circles: [], rects: [], lines: [])
        case .check:
            return OBIconSpec(viewBoxWidth: 24.0, viewBoxHeight: 24.0, paths: ["M5 12l5 5l10 -10"], circles: [], rects: [], lines: [])
        case .checked:
            return OBIconSpec(viewBoxWidth: 24.0, viewBoxHeight: 24.0, paths: ["M12 12m-9 0a9 9 0 1 0 18 0a9 9 0 1 0 -18 0", "M9 12l2 2l4 -4"], circles: [], rects: [], lines: [])
        case .save:
            return OBIconSpec(viewBoxWidth: 24.0, viewBoxHeight: 24.0, paths: ["M15.2 3a2 2 0 0 1 1.4.6l3.8 3.8a2 2 0 0 1 .6 1.4V19a2 2 0 0 1-2 2H5a2 2 0 0 1-2-2V5a2 2 0 0 1 2-2z", "M17 21v-7a1 1 0 0 0-1-1H8a1 1 0 0 0-1 1v7", "M7 3v4a1 1 0 0 0 1 1h7"], circles: [], rects: [], lines: [])
        case .close:
            return OBIconSpec(viewBoxWidth: 24.0, viewBoxHeight: 24.0, paths: ["M18 6l-12 12", "M6 6l12 12"], circles: [], rects: [], lines: [])
        case .chevronRight:
            return OBIconSpec(viewBoxWidth: 24.0, viewBoxHeight: 24.0, paths: ["M9 6l6 6l-6 6"], circles: [], rects: [], lines: [])
        case .chevronDown:
            return OBIconSpec(viewBoxWidth: 24.0, viewBoxHeight: 24.0, paths: ["M6 9l6 6l6 -6"], circles: [], rects: [], lines: [])
        case .copy:
            return OBIconSpec(viewBoxWidth: 24.0, viewBoxHeight: 24.0, paths: ["M4.012 16.737a2.005 2.005 0 0 1 -1.012 -1.737v-10c0 -1.1 .9 -2 2 -2h10c.75 0 1.158 .385 1.5 1", "M7 7m0 2.667a2.667 2.667 0 0 1 2.667 -2.667h8.666a2.667 2.667 0 0 1 2.667 2.667v8.666a2.667 2.667 0 0 1 -2.667 2.667h-8.666a2.667 2.667 0 0 1 -2.667 -2.667z"], circles: [], rects: [], lines: [])
        case .externalLink:
            return OBIconSpec(viewBoxWidth: 24.0, viewBoxHeight: 24.0, paths: ["M12 6h-6a2 2 0 0 0 -2 2v10a2 2 0 0 0 2 2h10a2 2 0 0 0 2 -2v-6", "M11 13l9 -9", "M15 4h5v5"], circles: [], rects: [], lines: [])
        case .fileText:
            return OBIconSpec(viewBoxWidth: 24.0, viewBoxHeight: 24.0, paths: ["M14 3v4a1 1 0 0 0 1 1h4", "M17 21h-10a2 2 0 0 1 -2 -2v-14a2 2 0 0 1 2 -2h7l5 5v11a2 2 0 0 1 -2 2z", "M9 17h6", "M9 13h6"], circles: [], rects: [], lines: [])
        case .user:
            return OBIconSpec(viewBoxWidth: 24.0, viewBoxHeight: 24.0, paths: ["M8 7a4 4 0 1 0 8 0a4 4 0 0 0 -8 0", "M6 21v-2a4 4 0 0 1 4 -4h4a4 4 0 0 1 4 4v2"], circles: [], rects: [], lines: [])
        case .play:
            return OBIconSpec(viewBoxWidth: 24.0, viewBoxHeight: 24.0, paths: ["M6 4v16a1 1 0 0 0 1.524 .852l13 -8a1 1 0 0 0 0 -1.704l-13 -8a1 1 0 0 0 -1.524 .852z"], circles: [], rects: [], lines: [])
        case .focus:
            return OBIconSpec(viewBoxWidth: 24.0, viewBoxHeight: 24.0, paths: ["M3 7V5a2 2 0 0 1 2-2h2", "M17 3h2a2 2 0 0 1 2 2v2", "M21 17v2a2 2 0 0 1-2 2h-2", "M7 21H5a2 2 0 0 1-2-2v-2"], circles: [(12.0, 12.0, 3.0)], rects: [], lines: [])
        case .target:
            return OBIconSpec(viewBoxWidth: 24.0, viewBoxHeight: 24.0, paths: [], circles: [(12.0, 12.0, 10.0), (12.0, 12.0, 6.0), (12.0, 12.0, 2.0)], rects: [], lines: [])
        case .expand:
            return OBIconSpec(viewBoxWidth: 24.0, viewBoxHeight: 24.0, paths: ["m15 15 6 6", "m15 9 6-6", "M21 16v5h-5", "M21 8V3h-5", "M3 16v5h5", "m3 21 6-6", "M3 8V3h5", "M9 9 3 3"], circles: [], rects: [], lines: [])
        case .gear:
            return OBIconSpec(viewBoxWidth: 32.0, viewBoxHeight: 32.0, paths: ["m30,17.5v-3l-3.388-1.355c-.25-.933-.617-1.815-1.089-2.633l1.436-3.351-2.121-2.121-3.351,1.436c-.817-.472-1.7-.838-2.633-1.089l-1.355-3.388h-3l-1.355,3.388c-.933.25-1.815.617-2.633,1.089l-3.351-1.436-2.121,2.121 1.436,3.351c-.472.817-.838,1.7-1.089,2.633l-3.388,1.355v3l3.388,1.355c.25.933.617,1.815,1.089,2.633l-1.436,3.351 2.121,2.121 3.351-1.436c.817.472 1.7.838 2.633,1.089l1.355,3.388h3l1.355-3.388c.933-.25 1.815-.617 2.633-1.089l3.351,1.436 2.121-2.121-1.436-3.351c.472-.817.838-1.7 1.089-2.633l3.388-1.355Z"], circles: [(16.0, 16.0, 5.0)], rects: [], lines: [])
        case .sliders:
            return OBIconSpec(viewBoxWidth: 24.0, viewBoxHeight: 24.0, paths: [], circles: [], rects: [], lines: [(3.0, 5.0, 10.0, 5.0), (14.0, 3.0, 14.0, 7.0), (14.0, 5.0, 21.0, 5.0), (3.0, 12.0, 8.0, 12.0), (8.0, 10.0, 8.0, 14.0), (12.0, 12.0, 21.0, 12.0), (3.0, 19.0, 12.0, 19.0), (16.0, 17.0, 16.0, 21.0), (16.0, 19.0, 21.0, 19.0)])
        case .trash:
            return OBIconSpec(viewBoxWidth: 24.0, viewBoxHeight: 24.0, paths: ["M4 7l16 0", "M10 11l0 6", "M14 11l0 6", "M5 7l1 12a2 2 0 0 0 2 2h8a2 2 0 0 0 2 -2l1 -12", "M9 7v-3a1 1 0 0 1 1 -1h4a1 1 0 0 1 1 1v3"], circles: [], rects: [], lines: [])
        case .info:
            return OBIconSpec(viewBoxWidth: 24.0, viewBoxHeight: 24.0, paths: ["M3 12a9 9 0 1 0 18 0a9 9 0 0 0 -18 0", "M12 9h.01", "M11 12h1v4h1"], circles: [], rects: [], lines: [])
        case .alert:
            return OBIconSpec(viewBoxWidth: 24.0, viewBoxHeight: 24.0, paths: ["m21.73 18-8-14a2 2 0 0 0-3.48 0l-8 14A2 2 0 0 0 4 21h16a2 2 0 0 0 1.73-3", "M12 9v4", "M12 17h.01"], circles: [], rects: [], lines: [])
        case .globe:
            return OBIconSpec(viewBoxWidth: 48.0, viewBoxHeight: 48.0, paths: ["M36.6225 22.1264C34.6145 19.2959 32.3651 15.7913 28.4377 17.3428C24.4307 18.9257 30.0493 23.15 25.2064 26.9189C22.1135 29.3259 22.8515 31.6477 23.9478 33", "M14 30L15.336 28.0984C16.3999 26.5841 16.557 24.5077 15.7357 22.8151L15.5751 22.4842C14.5131 20.2955 15.1651 17.5604 17.0607 16.253L17.3292 16.0677C18.2109 15.4596 18.808 14.4478 18.9613 13.3023C19.1316 12.0291 18.7338 10.7433 17.8962 9.85981L15.3599 7.24048", "M23.0628 5C22.3771 9.64991 27.3946 14.948 33.7332 10.0381", "M23 33C30.732 33 37 26.732 37 19C37 11.268 30.732 5 23 5C15.268 5 9 11.268 9 19C9 26.732 15.268 33 23 33Z", "M23 43V38", "M16 43H30", "M38 3.99994L36.435 5.56491C43.855 12.9849 43.855 25.015 36.435 32.435C29.0151 39.8549 16.9849 39.8549 9.56497 32.435L7.99997 34"], circles: [], rects: [], lines: [])
        case .link:
            return OBIconSpec(viewBoxWidth: 24.0, viewBoxHeight: 24.0, paths: ["M9 15l6 -6", "M11 6l.463 -.536a5 5 0 0 1 7.071 7.072l-.534 .464", "M13 18l-.397 .534a5.068 5.068 0 0 1 -7.127 0a4.972 4.972 0 0 1 0 -7.071l.524 -.463"], circles: [], rects: [], lines: [])
        case .lock:
            return OBIconSpec(viewBoxWidth: 24.0, viewBoxHeight: 24.0, paths: ["M5 13a2 2 0 0 1 2 -2h10a2 2 0 0 1 2 2v6a2 2 0 0 1 -2 2h-10a2 2 0 0 1 -2 -2v-6z", "M11 16a1 1 0 1 0 2 0a1 1 0 0 0 -2 0", "M8 11v-4a4 4 0 1 1 8 0v4"], circles: [], rects: [], lines: [])
        case .send:
            return OBIconSpec(viewBoxWidth: 24.0, viewBoxHeight: 24.0, paths: ["M10 14l11 -11", "M21 3l-6.5 18a.55 .55 0 0 1 -1 0l-3.5 -7l-7 -3.5a.55 .55 0 0 1 0 -1l18 -6.5"], circles: [], rects: [], lines: [])
        case .clock:
            return OBIconSpec(viewBoxWidth: 24.0, viewBoxHeight: 24.0, paths: ["M3 12a9 9 0 1 0 18 0a9 9 0 0 0 -18 0", "M12 7v5l3 3"], circles: [], rects: [], lines: [])
        case .phone:
            return OBIconSpec(viewBoxWidth: 32.0, viewBoxHeight: 32.0, paths: ["m21.3832,18.2745l-3.1744,3.9688c-3.4906-2.0516-6.3996-4.9606-8.4513-8.4513l3.9702-3.1756L9.9013,1.9994l-6.4617,1.6761c-.9444.2466-1.555,1.1606-1.4212,2.1274,1.7626,12.5517,11.6278,22.4169,24.1795,24.1795.9665.1332,1.8799-.4773,2.1264-1.4212l1.6758-6.4603-8.6168-3.8264Z", "m19,8c2.7614,0,5,2.2386,5,5", "m19,3c5.5228,0,10,4.4772,10,10"], circles: [], rects: [], lines: [])
        case .book:
            return OBIconSpec(viewBoxWidth: 48.0, viewBoxHeight: 48.0, paths: ["M24 40.5V41L24 10V10.5", "M24 41C31.0005 36.9995 37.9995 36.9995 45 41V10.0003C37.9995 5.99989 31.0005 5.99989 24 10.0003C16.9995 5.99989 10.0005 5.99989 3 10.0003V41C10.0005 36.9995 16.9995 36.9995 24 41Z", "M30 16.5C32.8362 15.1345 36.5662 15.06 39.5 16.2763", "M30 23.5832C32.8362 22.2178 36.5662 22.1432 39.5 23.3596", "M30 30.6665C32.8362 29.301 36.5662 29.2265 39.5 30.4428"], circles: [], rects: [], lines: [])
        case .youtube:
            return OBIconSpec(viewBoxWidth: 24.0, viewBoxHeight: 24.0, paths: ["M2 8a4 4 0 0 1 4 -4h12a4 4 0 0 1 4 4v8a4 4 0 0 1 -4 4h-12a4 4 0 0 1 -4 -4v-8z", "M10 9l5 3l-5 3z"], circles: [], rects: [], lines: [])
        case .instagram:
            return OBIconSpec(viewBoxWidth: 24.0, viewBoxHeight: 24.0, paths: ["M4 8a4 4 0 0 1 4 -4h8a4 4 0 0 1 4 4v8a4 4 0 0 1 -4 4h-8a4 4 0 0 1 -4 -4z", "M9 12a3 3 0 1 0 6 0a3 3 0 0 0 -6 0", "M16.5 7.5v.01"], circles: [], rects: [], lines: [])
        case .twitterX:
            return OBIconSpec(viewBoxWidth: 24.0, viewBoxHeight: 24.0, paths: ["M4 4l11.733 16h4.267l-11.733 -16z", "M4 20l6.768 -6.768m2.46 -2.46l6.772 -6.772"], circles: [], rects: [], lines: [])
        case .threads:
            return OBIconSpec(viewBoxWidth: 24.0, viewBoxHeight: 24.0, paths: ["M19 7.5c-1.333 -3 -3.667 -4.5 -7 -4.5c-5 0 -8 2.5 -8 9s3.5 9 8 9s7 -3 7 -5s-1 -5 -7 -5c-2.5 0 -3 1.25 -3 2.5c0 1.5 1 2.5 2.5 2.5c2.5 0 3.5 -1.5 3.5 -5s-2 -4 -3 -4s-1.833 .333 -2.5 1"], circles: [], rects: [], lines: [])
        case .filter:
            return OBIconSpec(viewBoxWidth: 24.0, viewBoxHeight: 24.0, paths: ["M10 20a1 1 0 0 0 .553.895l2 1A1 1 0 0 0 14 21v-7a2 2 0 0 1 .517-1.341L21.74 4.67A1 1 0 0 0 21 3H3a1 1 0 0 0-.742 1.67l7.225 7.989A2 2 0 0 1 10 14z"], circles: [], rects: [], lines: [])
        case .dotsHorizontal:
            return OBIconSpec(viewBoxWidth: 24.0, viewBoxHeight: 24.0, paths: ["M5 12m-1 0a1 1 0 1 0 2 0a1 1 0 1 0 -2 0", "M12 12m-1 0a1 1 0 1 0 2 0a1 1 0 1 0 -2 0", "M19 12m-1 0a1 1 0 1 0 2 0a1 1 0 1 0 -2 0"], circles: [], rects: [], lines: [])
        case .pen:
            return OBIconSpec(viewBoxWidth: 32, viewBoxHeight: 32, paths: ["m10.5,27.5l-8,2 2-8L22.257,3.743c1.657-1.657,4.343-1.657,6,0s1.657,4.343,0,6L10.5,27.5Z"], circles: [], rects: [], lines: [])
        case .download:
            return OBIconSpec(viewBoxWidth: 24, viewBoxHeight: 24, paths: ["M21 15v4a2 2 0 0 1-2 2H5a2 2 0 0 1-2-2v-4", "M12 15V3", "m7 10 5 5 5-5"], circles: [], rects: [], lines: [])
        case .upload:
            return OBIconSpec(viewBoxWidth: 24, viewBoxHeight: 24, paths: ["M21 15v4a2 2 0 0 1-2 2H5a2 2 0 0 1-2-2v-4", "M12 3v12", "m17 8-5-5-5 5"], circles: [], rects: [], lines: [])
        case .users:
            return OBIconSpec(viewBoxWidth: 24, viewBoxHeight: 24, paths: ["M9 7m-4 0a4 4 0 1 0 8 0a4 4 0 1 0 -8 0", "M3 21v-2a4 4 0 0 1 4 -4h4a4 4 0 0 1 4 4v2", "M16 3.13a4 4 0 0 1 0 7.75", "M21 21v-2a4 4 0 0 0 -3 -3.85"], circles: [], rects: [], lines: [])
        case .userPlus:
            return OBIconSpec(viewBoxWidth: 24, viewBoxHeight: 24, paths: ["M8 7a4 4 0 1 0 8 0a4 4 0 0 0 -8 0", "M6 21v-2a4 4 0 0 1 4 -4h4", "M16 19h6", "M19 16v6"], circles: [], rects: [], lines: [])
        case .sidebar:
            return OBIconSpec(viewBoxWidth: 24, viewBoxHeight: 24, paths: ["M4 4m0 2a2 2 0 0 1 2 -2h12a2 2 0 0 1 2 2v12a2 2 0 0 1 -2 2h-12a2 2 0 0 1 -2 -2z", "M15 4l0 16"], circles: [], rects: [], lines: [])
        case .list:
            return OBIconSpec(viewBoxWidth: 24, viewBoxHeight: 24, paths: ["M9 6l11 0", "M9 12l11 0", "M9 18l11 0", "M5 6l0 .01", "M5 12l0 .01", "M5 18l0 .01"], circles: [], rects: [], lines: [])
        case .message:
            return OBIconSpec(viewBoxWidth: 24, viewBoxHeight: 24, paths: ["M2.992 16.342a2 2 0 0 1 .094 1.167l-1.065 3.29a1 1 0 0 0 1.236 1.168l3.413-.998a2 2 0 0 1 1.099.092 10 10 0 1 0-4.777-4.719"], circles: [], rects: [], lines: [])
        case .muted:
            return OBIconSpec(viewBoxWidth: 24, viewBoxHeight: 24, paths: ["M11 4.702a.705.705 0 0 0-1.203-.498L6.413 7.587A1.4 1.4 0 0 1 5.416 8H3a1 1 0 0 0-1 1v6a1 1 0 0 0 1 1h2.416a1.4 1.4 0 0 1 .997.413l3.383 3.384A.705.705 0 0 0 11 19.298z", "M22 9L16 15", "M16 9L22 15"], circles: [], rects: [], lines: [])
        case .moon:
            return OBIconSpec(viewBoxWidth: 24, viewBoxHeight: 24, paths: ["M12 3c.132 0 .263 0 .393 0a7.5 7.5 0 0 0 7.92 12.446a9 9 0 1 1 -8.313 -12.454z"], circles: [], rects: [], lines: [])
        case .cloud:
            return OBIconSpec(viewBoxWidth: 24, viewBoxHeight: 24, paths: ["M17.5 19H9a7 7 0 1 1 6.71-9h1.79a4.5 4.5 0 1 1 0 9Z"], circles: [], rects: [], lines: [])
        case .code:
            return OBIconSpec(viewBoxWidth: 24, viewBoxHeight: 24, paths: ["m16 18 6-6-6-6", "m8 6-6 6 6 6"], circles: [], rects: [], lines: [])
        case .arrowUp:
            return OBIconSpec(viewBoxWidth: 24, viewBoxHeight: 24, paths: ["M12 5l0 14", "M16 9l-4 -4", "M8 9l4 -4"], circles: [], rects: [], lines: [])
        case .arrowDown:
            return OBIconSpec(viewBoxWidth: 24, viewBoxHeight: 24, paths: ["M12 5l0 14", "M16 15l-4 4", "M8 15l4 4"], circles: [], rects: [], lines: [])
        case .camera:
            return OBIconSpec(viewBoxWidth: 24, viewBoxHeight: 24, paths: ["M13.997 4a2 2 0 0 1 1.76 1.05l.486.9A2 2 0 0 0 18.003 7H20a2 2 0 0 1 2 2v9a2 2 0 0 1-2 2H4a2 2 0 0 1-2-2V9a2 2 0 0 1 2-2h1.997a2 2 0 0 0 1.759-1.048l.489-.904A2 2 0 0 1 10.004 4z"], circles: [(12, 13, 3)], rects: [], lines: [])
        case .chart:
            return OBIconSpec(viewBoxWidth: 24, viewBoxHeight: 24, paths: ["M3 13a1 1 0 0 1 1 -1h4a1 1 0 0 1 1 1v6a1 1 0 0 1 -1 1h-4a1 1 0 0 1 -1 -1z", "M9 5a1 1 0 0 1 1 -1h4a1 1 0 0 1 1 1v14a1 1 0 0 1 -1 1h-4a1 1 0 0 1 -1 -1z", "M15 9a1 1 0 0 1 1 -1h4a1 1 0 0 1 1 1v10a1 1 0 0 1 -1 1h-4a1 1 0 0 1 -1 -1z", "M4 20h14"], circles: [], rects: [], lines: [])
        case .bell:
            return OBIconSpec(viewBoxWidth: 24, viewBoxHeight: 24, paths: ["M14.235 19c.865 0 1.322 1.024 .745 1.668a3.992 3.992 0 0 1 -2.98 1.332a3.992 3.992 0 0 1 -2.98 -1.332c-.552 -.616 -.158 -1.579 .634 -1.661l.11 -.006h4.471z", "M12 2c1.358 0 2.506 .903 2.875 2.141l.046 .171l.008 .043a8.013 8.013 0 0 1 4.024 6.069l.028 .287l.019 .289v2.931l.021 .136a3 3 0 0 0 1.143 1.847l.167 .117l.162 .099c.86 .487 .56 1.766 -.377 1.864l-.116 .006h-16c-1.028 0 -1.387 -1.364 -.493 -1.87a3 3 0 0 0 1.472 -2.063l.021 -.143l.001 -2.97a8 8 0 0 1 3.821 -6.454l.248 -.146l.01 -.043a3.003 3.003 0 0 1 2.562 -2.29l.182 -.017l.176 -.004z"], circles: [], rects: [], lines: [])
        case .bellOff:
            return OBIconSpec(viewBoxWidth: 24, viewBoxHeight: 24, paths: ["M10.268 21a2 2 0 0 0 3.464 0", "M17 17H4a1 1 0 0 1-.74-1.673C4.59 13.956 6 12.499 6 8a6 6 0 0 1 .258-1.742", "m2 2 20 20", "M8.668 3.01A6 6 0 0 1 18 8c0 2.687.77 4.653 1.707 6.05"], circles: [], rects: [], lines: [])
        case .gauge:
            return OBIconSpec(viewBoxWidth: 24, viewBoxHeight: 24, paths: ["M3.34 19a10 10 0 1 1 17.32 0", "m12 14 4-4"], circles: [], rects: [], lines: [])
        case .mail:
            return OBIconSpec(viewBoxWidth: 24, viewBoxHeight: 24, paths: ["M3 7a2 2 0 0 1 2 -2h14a2 2 0 0 1 2 2v10a2 2 0 0 1 -2 2h-14a2 2 0 0 1 -2 -2v-10z", "M3 7l9 6l9 -6"], circles: [], rects: [], lines: [])
        case .hash:
            return OBIconSpec(viewBoxWidth: 24, viewBoxHeight: 24, paths: ["M5 9l14 0", "M5 15l14 0", "M11 4l-4 16", "M17 4l-4 16"], circles: [], rects: [], lines: [])
        case .radio:
            return OBIconSpec(viewBoxWidth: 24, viewBoxHeight: 24, paths: ["M16.247 7.761a6 6 0 0 1 0 8.478", "M7.753 16.239a6 6 0 0 1 0-8.478", "M19.075 4.933a10 10 0 0 1 0 14.134", "M4.925 19.067a10 10 0 0 1 0-14.134"], circles: [(12, 12, 2)], rects: [], lines: [])
        case .layers:
            return OBIconSpec(viewBoxWidth: 24, viewBoxHeight: 24, paths: ["M12 2l-8 4l8 4l8 -4l-8 -4", "M4 10l8 4l8 -4", "M4 14l8 4l8 -4", "M4 18l8 4l8 -4"], circles: [], rects: [], lines: [])
        case .eyeOff:
            return OBIconSpec(viewBoxWidth: 24, viewBoxHeight: 24, paths: ["M10.585 10.587a2 2 0 0 0 2.829 2.828", "M16.681 16.673a8.717 8.717 0 0 1 -4.681 1.327c-3.6 0 -6.6 -2 -9 -6c1.272 -2.12 2.712 -3.678 4.32 -4.674m2.86 -1.146a9.055 9.055 0 0 1 1.82 -.18c3.6 0 6.6 2 9 6c-.666 1.11 -1.379 2.067 -2.138 2.87", "M3 3l18 18"], circles: [], rects: [], lines: [])
        case .userCheck:
            return OBIconSpec(viewBoxWidth: 24, viewBoxHeight: 24, paths: ["M8 7a4 4 0 1 0 8 0a4 4 0 0 0 -8 0", "M6 21v-2a4 4 0 0 1 4 -4h4", "M15 19l2 2l4 -4"], circles: [], rects: [], lines: [])
        case .folder:
            return OBIconSpec(viewBoxWidth: 24, viewBoxHeight: 24, paths: ["M3 7V5Q3 4 5 4H9L12 7H20Q22 7 22 9V18Q22 20 20 20H4Q2 20 2 18V8Q2 7 3 7H12"], circles: [], rects: [], lines: [])
        case .folderPlus:
            return OBIconSpec(viewBoxWidth: 24, viewBoxHeight: 24, paths: ["M2 9V6Q2 4 4 4H9L12 7H20Q22 7 22 9V12M2 9V18Q2 20 4 20H12M15 17H23M19 13V21"], circles: [], rects: [], lines: [])
        case .bolt:
            return OBIconSpec(viewBoxWidth: 24, viewBoxHeight: 24, paths: ["M14 2L4 14H11L10 22L20 10H13Z"], circles: [], rects: [], lines: [])
        case .mic:
            return OBIconSpec(viewBoxWidth: 24, viewBoxHeight: 24, paths: ["M9 5a3 3 0 0 1 6 0v6a3 3 0 0 1 -6 0ZM5 10v1a7 7 0 0 0 14 0v-1M12 18v4M9 22h6"], circles: [], rects: [], lines: [])
        case .flag:
            return OBIconSpec(viewBoxWidth: 24, viewBoxHeight: 24, paths: ["M5 22V4Q9 1 13 4Q17 7 21 4V14Q17 17 13 14Q9 11 5 14"], circles: [], rects: [], lines: [])
        case .pin:
            return OBIconSpec(viewBoxWidth: 24, viewBoxHeight: 24, paths: ["M9 3H19M10 3V11L6 15H22L18 11V3M14 15V22"], circles: [], rects: [], lines: [])
        case .power:
            return OBIconSpec(viewBoxWidth: 24, viewBoxHeight: 24, paths: ["M12 2V11M6 5a9 9 0 1 0 12 0"], circles: [], rects: [], lines: [])
        case .shuffle:
            return OBIconSpec(viewBoxWidth: 24, viewBoxHeight: 24, paths: ["M3 6H6C10 6 14 18 18 18H21M18 15L21 18L18 21M3 18H6Q8 18 10 15M14 9Q16 6 18 6H21M18 3L21 6L18 9"], circles: [], rects: [], lines: [])
        case .screen:
            return OBIconSpec(viewBoxWidth: 24, viewBoxHeight: 24, paths: ["M9 21H15M12 17V21M4 3H20Q22 3 22 5V15Q22 17 20 17H4Q2 17 2 15V5Q2 3 4 3Z"], circles: [], rects: [], lines: [])
        case .archive:
            return OBIconSpec(viewBoxWidth: 24, viewBoxHeight: 24, paths: ["M3 4H21V9H3ZM5 9V20H19V9M10 13H14"], circles: [], rects: [], lines: [])
        case .calendar:
            return OBIconSpec(viewBoxWidth: 24, viewBoxHeight: 24, paths: ["M7 2V6M17 2V6M3 10H21M5 4H19Q21 4 21 6V19Q21 21 19 21H5Q3 21 3 19V6Q3 4 5 4Z"], circles: [], rects: [], lines: [])
        case .pause:
            return OBIconSpec(viewBoxWidth: 24, viewBoxHeight: 24, paths: ["M8 5v14", "M16 5v14"], circles: [], rects: [], lines: [])
        case .plus:
            return OBIconSpec(viewBoxWidth: 24, viewBoxHeight: 24, paths: ["M12 5v14", "M5 12h14"], circles: [], rects: [], lines: [])
        case .minus:
            return OBIconSpec(viewBoxWidth: 24, viewBoxHeight: 24, paths: ["M5 12h14"], circles: [], rects: [], lines: [])
        case .stop:
            return OBIconSpec(viewBoxWidth: 24, viewBoxHeight: 24, paths: [], circles: [], rects: [(6, 6, 12, 12, 2.5)], lines: [])
        }
    }
}

struct OBIconSpec: Sendable {
    let viewBoxWidth: CGFloat
    let viewBoxHeight: CGFloat
    let paths: [String]
    let circles: [(CGFloat, CGFloat, CGFloat)]
    let rects: [(CGFloat, CGFloat, CGFloat, CGFloat, CGFloat)]
    let lines: [(CGFloat, CGFloat, CGFloat, CGFloat)]
}

// MARK: - Interactive ItsHover Icon View

struct OBIconView: View {
    let icon: OBIcon
    var size: CGFloat = 15
    var strokeWidth: CGFloat? = nil
    var isHovered: Bool? = nil

    @State private var localHovered = false
    @OBReducedMotion private var reduceMotion

    private var activeHover: Bool {
        (isHovered ?? localHovered) && !reduceMotion
    }

    private var resolvedStrokeWidth: CGFloat {
        if let strokeWidth { return strokeWidth }
        return max(1.35, min(2.0, size * 0.115))
    }

    var body: some View {
        OBVectorIconShape(spec: icon.spec)
            .stroke(
                style: StrokeStyle(
                    lineWidth: resolvedStrokeWidth,
                    lineCap: .round,
                    lineJoin: .round
                )
            )
            .frame(width: size, height: size)
            .scaleEffect(hoverScale)
            .rotationEffect(.degrees(hoverRotation))
            .offset(x: hoverOffset.width, y: hoverOffset.height)
            .animation(reduceMotion ? nil : .spring(response: 0.28, dampingFraction: 0.62), value: activeHover)
            .onHover { hovering in
                if isHovered == nil {
                    localHovered = hovering
                }
            }
            .accessibilityHidden(true)
    }

    private var hoverScale: CGFloat {
        guard activeHover else { return 1.0 }
        switch icon.hoverStyle {
        case .pop, .pulseScale: return 1.12
        case .bounce: return 1.06
        default: return 1.04
        }
    }

    private var hoverRotation: Double {
        guard activeHover else { return 0 }
        switch icon.hoverStyle {
        case .spin: return 90
        case .spinBack: return -24
        case .tilt: return -10
        case .wiggle: return 10
        case .fly: return -6
        default: return 0
        }
    }

    private var hoverOffset: CGSize {
        guard activeHover else { return .zero }
        switch icon.hoverStyle {
        case .bounce: return CGSize(width: 0, height: -1.5)
        case .nudgeRight: return CGSize(width: 1.5, height: 0)
        case .nudgeDown: return CGSize(width: 0, height: 1.5)
        case .fly: return CGSize(width: 1.5, height: -1.5)
        default: return .zero
        }
    }
}

// MARK: - SwiftUI Shape & SVG Path Engine

private struct OBVectorIconShape: Shape {
    let spec: OBIconSpec

    func path(in rect: CGRect) -> Path {
        let sx = rect.width / max(spec.viewBoxWidth, 1)
        let sy = rect.height / max(spec.viewBoxHeight, 1)
        let scale = min(sx, sy)
        let ox = rect.minX + (rect.width - spec.viewBoxWidth * scale) / 2
        let oy = rect.minY + (rect.height - spec.viewBoxHeight * scale) / 2

        var combined = Path()
        for d in spec.paths {
            combined.addPath(OBSVGPathParser.parse(d))
        }
        for (cx, cy, r) in spec.circles {
            combined.addEllipse(in: CGRect(x: cx - r, y: cy - r, width: r * 2, height: r * 2))
        }
        for (x, y, w, h, rx) in spec.rects {
            let rRect = CGRect(x: x, y: y, width: w, height: h)
            if rx > 0 {
                combined.addRoundedRect(in: rRect, cornerSize: CGSize(width: rx, height: rx))
            } else {
                combined.addRect(rRect)
            }
        }
        for (x1, y1, x2, y2) in spec.lines {
            combined.move(to: CGPoint(x: x1, y: y1))
            combined.addLine(to: CGPoint(x: x2, y: y2))
        }

        let transform = CGAffineTransform(translationX: ox, y: oy).scaledBy(x: scale, y: scale)
        return combined.applying(transform)
    }
}

private enum OBSVGPathParser {
    static func parse(_ d: String) -> Path {
        var path = Path()
        let chars = Array(d.utf8)
        let count = chars.count
        var i = 0

        func skipSeparators() {
            while i < count {
                let c = chars[i]
                if c == 32 || c == 44 || c == 9 || c == 10 || c == 13 { // space, comma, tab, LF, CR
                    i += 1
                } else {
                    break
                }
            }
        }

        func isCommand(_ byte: UInt8) -> Bool {
            (byte >= 65 && byte <= 90) || (byte >= 97 && byte <= 122)
        }

        func readNumber() -> CGFloat? {
            skipSeparators()
            guard i < count else { return nil }
            let start = i
            if chars[i] == 43 || chars[i] == 45 { i += 1 } // + or -
            var hasDigits = false
            while i < count && chars[i] >= 48 && chars[i] <= 57 {
                hasDigits = true
                i += 1
            }
            if i < count && chars[i] == 46 { // .
                i += 1
                while i < count && chars[i] >= 48 && chars[i] <= 57 {
                    hasDigits = true
                    i += 1
                }
            }
            guard hasDigits else {
                i = start
                return nil
            }
            if i < count && (chars[i] == 101 || chars[i] == 69) { // e or E
                let expStart = i
                i += 1
                if i < count && (chars[i] == 43 || chars[i] == 45) { i += 1 }
                var expDigits = false
                while i < count && chars[i] >= 48 && chars[i] <= 57 {
                    expDigits = true
                    i += 1
                }
                if !expDigits { i = expStart }
            }
            guard let str = String(bytes: chars[start..<i], encoding: .utf8),
                  let val = Double(str) else { return nil }
            return CGFloat(val)
        }

        func readFlag() -> Bool? {
            skipSeparators()
            guard i < count else { return nil }
            if chars[i] == 48 { i += 1; return false }
            if chars[i] == 49 { i += 1; return true }
            return nil
        }

        var current = CGPoint.zero
        var subpathStart = CGPoint.zero
        var lastControl: CGPoint? = nil
        var lastCommand: UInt8 = 0

        while i < count {
            skipSeparators()
            guard i < count else { break }

            let startIndex = i
            var cmd: UInt8
            if isCommand(chars[i]) {
                cmd = chars[i]
                i += 1
            } else {
                // Implicit repetition of previous command (M -> L, m -> l)
                if lastCommand == 77 { cmd = 76 }      // M -> L
                else if lastCommand == 109 { cmd = 108 } // m -> l
                else if lastCommand != 0 { cmd = lastCommand }
                else { break }
            }

            switch cmd {
            case 77, 109: // M, m
                guard let x = readNumber(), let y = readNumber() else { break }
                let pt = cmd == 109 ? CGPoint(x: current.x + x, y: current.y + y) : CGPoint(x: x, y: y)
                path.move(to: pt)
                current = pt
                subpathStart = pt
                lastControl = nil

            case 76, 108: // L, l
                guard let x = readNumber(), let y = readNumber() else { break }
                let pt = cmd == 108 ? CGPoint(x: current.x + x, y: current.y + y) : CGPoint(x: x, y: y)
                path.addLine(to: pt)
                current = pt
                lastControl = nil

            case 72, 104: // H, h
                guard let x = readNumber() else { break }
                let pt = CGPoint(x: cmd == 104 ? current.x + x : x, y: current.y)
                path.addLine(to: pt)
                current = pt
                lastControl = nil

            case 86, 118: // V, v
                guard let y = readNumber() else { break }
                let pt = CGPoint(x: current.x, y: cmd == 118 ? current.y + y : y)
                path.addLine(to: pt)
                current = pt
                lastControl = nil

            case 67, 99: // C, c
                guard let x1 = readNumber(), let y1 = readNumber(),
                      let x2 = readNumber(), let y2 = readNumber(),
                      let x = readNumber(), let y = readNumber() else { break }
                let rel = cmd == 99
                let c1 = rel ? CGPoint(x: current.x + x1, y: current.y + y1) : CGPoint(x: x1, y: y1)
                let c2 = rel ? CGPoint(x: current.x + x2, y: current.y + y2) : CGPoint(x: x2, y: y2)
                let pt = rel ? CGPoint(x: current.x + x, y: current.y + y) : CGPoint(x: x, y: y)
                path.addCurve(to: pt, control1: c1, control2: c2)
                current = pt
                lastControl = c2

            case 83, 115: // S, s
                guard let x2 = readNumber(), let y2 = readNumber(),
                      let x = readNumber(), let y = readNumber() else { break }
                let rel = cmd == 115
                let c1: CGPoint
                if let prev = lastControl, (lastCommand == 67 || lastCommand == 99 || lastCommand == 83 || lastCommand == 115) {
                    c1 = CGPoint(x: 2 * current.x - prev.x, y: 2 * current.y - prev.y)
                } else {
                    c1 = current
                }
                let c2 = rel ? CGPoint(x: current.x + x2, y: current.y + y2) : CGPoint(x: x2, y: y2)
                let pt = rel ? CGPoint(x: current.x + x, y: current.y + y) : CGPoint(x: x, y: y)
                path.addCurve(to: pt, control1: c1, control2: c2)
                current = pt
                lastControl = c2

            case 81, 113: // Q, q
                guard let x1 = readNumber(), let y1 = readNumber(),
                      let x = readNumber(), let y = readNumber() else { break }
                let rel = cmd == 113
                let c1 = rel ? CGPoint(x: current.x + x1, y: current.y + y1) : CGPoint(x: x1, y: y1)
                let pt = rel ? CGPoint(x: current.x + x, y: current.y + y) : CGPoint(x: x, y: y)
                path.addQuadCurve(to: pt, control: c1)
                current = pt
                lastControl = c1

            case 65, 97: // A, a (SVG elliptical arc -> cubic Bezier approximation)
                guard let rxIn = readNumber(), let ryIn = readNumber(),
                      let xAxisRotation = readNumber(),
                      let largeArc = readFlag(), let sweep = readFlag(),
                      let x = readNumber(), let y = readNumber() else { break }
                let rel = cmd == 97
                let end = rel ? CGPoint(x: current.x + x, y: current.y + y) : CGPoint(x: x, y: y)
                addSVGArc(
                    to: &path,
                    from: current,
                    to: end,
                    rx: abs(rxIn),
                    ry: abs(ryIn),
                    angleDegrees: xAxisRotation,
                    largeArc: largeArc,
                    sweep: sweep
                )
                current = end
                lastControl = nil

            case 90, 122: // Z, z
                path.closeSubpath()
                current = subpathStart
                lastControl = nil

            default:
                break
            }

            guard i > startIndex else { break }
            lastCommand = cmd
        }

        return path
    }

    private static func addSVGArc(
        to path: inout Path,
        from p1: CGPoint,
        to p2: CGPoint,
        rx: CGFloat,
        ry: CGFloat,
        angleDegrees: CGFloat,
        largeArc: Bool,
        sweep: Bool
    ) {
        guard p1 != p2 else { return }
        guard rx > 0.0001 && ry > 0.0001 else {
            path.addLine(to: p2)
            return
        }

        let phi = angleDegrees * .pi / 180
        let cosPhi = cos(phi)
        let sinPhi = sin(phi)

        let dx2 = (p1.x - p2.x) / 2
        let dy2 = (p1.y - p2.y) / 2
        let x1p = cosPhi * dx2 + sinPhi * dy2
        let y1p = -sinPhi * dx2 + cosPhi * dy2

        var rx = rx
        var ry = ry
        let lambda = (x1p * x1p) / (rx * rx) + (y1p * y1p) / (ry * ry)
        if lambda > 1 {
            let root = sqrt(lambda)
            rx *= root
            ry *= root
        }

        let rx2 = rx * rx
        let ry2 = ry * ry
        let x1p2 = x1p * x1p
        let y1p2 = y1p * y1p

        let num = max(0, rx2 * ry2 - rx2 * y1p2 - ry2 * x1p2)
        let den = max(1e-9, rx2 * y1p2 + ry2 * x1p2)
        let sign: CGFloat = (largeArc == sweep) ? -1 : 1
        let factor = sign * sqrt(num / den)

        let cxp = factor * (rx * y1p / ry)
        let cyp = factor * (-ry * x1p / rx)

        let cx = cosPhi * cxp - sinPhi * cyp + (p1.x + p2.x) / 2
        let cy = sinPhi * cxp + cosPhi * cyp + (p1.y + p2.y) / 2

        func angleBetween(_ ux: CGFloat, _ uy: CGFloat, _ vx: CGFloat, _ vy: CGFloat) -> CGFloat {
            let dot = ux * vx + uy * vy
            let mag = max(1e-9, hypot(ux, uy) * hypot(vx, vy))
            let clamped = max(-1, min(1, dot / mag))
            let a = acos(clamped)
            return (ux * vy - uy * vx) < 0 ? -a : a
        }

        let ux = (x1p - cxp) / rx
        let uy = (y1p - cyp) / ry
        let vx = (-x1p - cxp) / rx
        let vy = (-y1p - cyp) / ry

        let theta1 = angleBetween(1, 0, ux, uy)
        var dTheta = angleBetween(ux, uy, vx, vy)
        if !sweep && dTheta > 0 { dTheta -= 2 * .pi }
        else if sweep && dTheta < 0 { dTheta += 2 * .pi }

        let segments = max(1, Int(ceil(abs(dTheta) / (.pi / 2))))
        let delta = dTheta / CGFloat(segments)
        let t = (4.0 / 3.0) * tan(delta / 4.0)

        for seg in 0..<segments {
            let a1 = theta1 + CGFloat(seg) * delta
            let a2 = a1 + delta
            let cos1 = cos(a1), sin1 = sin(a1)
            let cos2 = cos(a2), sin2 = sin(a2)

            let e1x = cos1 - t * sin1
            let e1y = sin1 + t * cos1
            let e2x = cos2 + t * sin2
            let e2y = sin2 - t * cos2

            func mapPoint(_ px: CGFloat, _ py: CGFloat) -> CGPoint {
                let sx = px * rx
                let sy = py * ry
                return CGPoint(
                    x: cosPhi * sx - sinPhi * sy + cx,
                    y: sinPhi * sx + cosPhi * sy + cy
                )
            }

            let c1 = mapPoint(e1x, e1y)
            let c2 = mapPoint(e2x, e2y)
            let endPt = mapPoint(cos2, sin2)
            path.addCurve(to: endPt, control1: c1, control2: c2)
        }
    }
}

/// Resolve legacy names at the view boundary. Keep native symbols for specialized
/// actions without a matching ItsHover glyph and for platform selection indicators.
struct OBImage: View {
    let name: String
    var size: CGFloat = 15

    var body: some View {
        if let icon = OBIcon.from(systemImage: name) {
            OBIconView(icon: icon, size: size, strokeWidth: max(1, size * 0.095))
                .scaleEffect(x: ["sidebar.left", "chevron.left"].contains(name) ? -1 : 1,
                             y: name == "chevron.up" ? -1 : 1)
        } else {
            Image(systemName: name)
        }
    }
}

extension Label where Title == Text, Icon == OBImage {
    init(_ title: String, obIcon: String) {
        self.init { Text(title) } icon: { OBImage(name: obIcon) }
    }
}

extension Button where Label == SwiftUI.Label<Text, OBImage> {
    init(_ title: String, obIcon: String, role: ButtonRole? = nil, action: @escaping () -> Void) {
        self.init(role: role, action: action) { SwiftUI.Label(title, obIcon: obIcon) }
    }
}

extension Menu where Label == SwiftUI.Label<Text, OBImage> {
    init(_ title: String, obIcon: String, @ViewBuilder content: () -> Content) {
        self.init(content: content) { SwiftUI.Label(title, obIcon: obIcon) }
    }
}

extension Toggle where Label == SwiftUI.Label<Text, OBImage> {
    init(_ title: String, obIcon: String, isOn: Binding<Bool>) {
        self.init(isOn: isOn) { SwiftUI.Label(title, obIcon: obIcon) }
    }
}
