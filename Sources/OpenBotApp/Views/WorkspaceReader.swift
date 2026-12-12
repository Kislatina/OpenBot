import SwiftUI

/// A read-only view over the original Markdown. Fenced examples keep their literal contents.
struct WorkspaceReader: View {
    let source: String
    let title: String

    private var lines: [String] {
        var lines = source.components(separatedBy: "\n").map { $0.replacingOccurrences(of: "\r", with: "") }
        if lines.first == "---", let end = lines.dropFirst().firstIndex(of: "---") {
            lines.removeFirst(end + 1)
        }
        if let first = lines.firstIndex(where: { !$0.isEmpty }), lines[first] == "# " + title {
            lines.remove(at: first)
        }
        return lines
    }

    private var content: Text {
        var code = false
        var output = Text("")
        var separator = ""
        for line in lines {
            if line.hasPrefix("~~~") || line.hasPrefix(String(repeating: "\u{60}", count: 3)) {
                code.toggle()
                continue
            }
            if !code && line.isEmpty {
                if !separator.isEmpty { separator = "\n\n" }
                continue
            }
            var value = line
            let heading = code ? 0 : value.prefix(while: { $0 == "#" }).count
            let isHeading = (1...6).contains(heading) && value.dropFirst(heading).first == " "
            if isHeading { value.removeFirst(heading + 1) }
            if !code && (value.hasPrefix("- ") || value.hasPrefix("* ")) {
                value = "• " + value.dropFirst(2)
            }
            let inline = code ? nil : try? AttributedString(markdown: value,
                options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))
            var row = inline.map { Text($0) } ?? Text(verbatim: value)
            if code { row = row.font(.system(size: 12.5, design: .monospaced)) }
            if isHeading { row = row.font(.system(size: heading < 3 ? 17 : 15, weight: .semibold)) }
            output = Text("\(output)\(separator)\(row)")
            separator = "\n"
        }
        return output
    }

    var body: some View {
        content.font(.system(size: 14)).lineSpacing(5)
            .textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
    }
}
