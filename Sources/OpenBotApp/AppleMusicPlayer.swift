import AppKit
import OpenBotCore

protocol AppleMusicPlayer: Sendable {
    func perform(_ command: AppleMusic) async -> String
}

struct SystemMusicPlayer: AppleMusicPlayer {
    static let bundleID = "com.apple.Music"

    func perform(_ command: AppleMusic) async -> String {
        guard NSWorkspace.shared.urlForApplication(withBundleIdentifier: Self.bundleID) != nil else {
            return "The Music app is not installed."
        }
        let arguments: [String]
        switch command {
        case .status: arguments = ["status"]
        case .pause: arguments = ["pause"]
        case .resume: arguments = ["resume"]
        case .next: arguments = ["next"]
        case .previous: arguments = ["previous"]
        case .search(let title): arguments = ["search", title]
        case .playTrack(let title): arguments = ["playTrack", title]
        case .playPlaylist(let title): arguments = ["playPlaylist", title]
        }
        // Run outside the main actor. Only the fixed program below is executable.
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        process.arguments = ["-e", Self.program] + arguments
        let output = Pipe()
        process.standardOutput = output
        process.standardError = output
        do {
            try process.run()
            let data = output.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            guard process.terminationStatus == 0 else { return "Could not communicate with Music." }
            return String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        } catch { return "Could not start the Music controller." }
    }

    static let program = """
    on run argv
        set op to item 1 of argv
        try
            tell application id "com.apple.Music"
                if op is in {"search", "playTrack", "playPlaylist"} then
                    set wanted to item 2 of argv
                    if op is "playPlaylist" then
                        set hits to (every user playlist whose name is wanted)
                    else if op is "playTrack" then
                        set hits to (every track of library playlist 1 whose name is wanted)
                    else
                        set hits to (search library playlist 1 for wanted)
                    end if
                    if (count hits) is 0 then return "No match in the Music library. Check the title."
                    if op is "search" or (count hits) > 1 then
                        set summary to "Library matches (nothing started):"
                        repeat with i from 1 to (count hits)
                            if i > 5 then exit repeat
                            set candidate to item i of hits
                            set summary to summary & linefeed & (name of candidate)
                            if op is not "playPlaylist" then set summary to summary & " — " & (artist of candidate)
                        end repeat
                        if op is not "search" then set summary to summary & linefeed & "Ambiguous title. Choose a unique title or select the item in Music."
                        return summary
                    end if
                    set chosen to item 1 of hits
                    if op is "playPlaylist" then
                        if (count tracks of chosen) is 0 then return "That playlist is empty."
                    end if
                    play chosen
                    return "Requested playback of " & wanted
                end if
                if not running then return "Music is not running. No active track."
                set playback to player state
                if playback is stopped then return "No active track. Choose a library track or playlist."
                if op is "status" then
                    set activeSong to current track
                    return (playback as text) & ": " & (name of activeSong) & " — " & (artist of activeSong)
                else if op is "pause" then
                    pause
                    return "Paused."
                else if op is "resume" then
                    if playback is not paused then return "Music is not paused."
                    play
                    return "Resumed."
                else if op is "next" then
                    next track
                    return "Requested next track."
                else if op is "previous" then
                    previous track
                    return "Requested previous track."
                end if
                return "Unsupported Music operation."
            end tell
        on error errText number errCode
            if errCode is in {-1743, -1744, -10004} then return "Access denied. Check System Settings > Privacy & Security > Automation > OpenBot > Music."
            if errCode is -1728 then return "No accessible track or playlist in Music."
            if errCode is in {-600, -10814} then return "Music is unavailable."
            return "Music could not complete the request (" & errCode & ")."
        end try
    end run
    """
}
