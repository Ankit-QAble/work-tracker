import SwiftUI

/// Tiny Markdown renderer for the MOM (headings, bullets, bold) — used for both the
/// in-app view and the email HTML, so they match.
enum MarkdownBlock {
    case h1(String), h2(String), bullet(String), paragraph(String)

    static func parse(_ markdown: String) -> [MarkdownBlock] {
        markdown.components(separatedBy: "\n").compactMap { raw in
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.isEmpty { return nil }
            if line.hasPrefix("### ") { return .h2(String(line.dropFirst(4))) }
            if line.hasPrefix("## ") { return .h2(String(line.dropFirst(3))) }
            if line.hasPrefix("# ") { return .h1(String(line.dropFirst(2))) }
            if line.hasPrefix("- ") || line.hasPrefix("* ") { return .bullet(String(line.dropFirst(2))) }
            return .paragraph(line)
        }
    }

    static func html(_ markdown: String) -> String {
        func esc(_ t: String) -> String {
            var s = t.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;").replacingOccurrences(of: ">", with: "&gt;")
            s = s.replacingOccurrences(of: #"\*\*(.+?)\*\*"#, with: "<b>$1</b>", options: .regularExpression)
            return s
        }
        var out = "", inList = false
        for block in parse(markdown) {
            if case .bullet(let t) = block {
                if !inList { out += "<ul style=\"margin:6px 0 6px 18px;padding:0;\">"; inList = true }
                out += "<li style=\"margin:4px 0;\">\(esc(t))</li>"
                continue
            }
            if inList { out += "</ul>"; inList = false }
            switch block {
            case .h1(let t): out += "<h2 style=\"margin:0 0 12px;font-size:20px;color:#2F5D8A;\">\(esc(t))</h2>"
            case .h2(let t): out += "<h3 style=\"margin:20px 0 6px;font-size:15px;color:#2F5D8A;\">\(esc(t))</h3>"
            case .paragraph(let t): out += "<p style=\"margin:6px 0;\">\(esc(t))</p>"
            case .bullet: break
            }
        }
        if inList { out += "</ul>" }
        return out
    }
}

struct MarkdownView: View {
    let markdown: String

    private func inline(_ s: String) -> Text {
        let attr = try? AttributedString(markdown: s, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))
        return Text(attr ?? AttributedString(s))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(Array(MarkdownBlock.parse(markdown).enumerated()), id: \.offset) { _, block in
                switch block {
                case .h1(let t): Text(t).font(.system(size: 17, weight: .bold)).padding(.bottom, 2)
                case .h2(let t): Text(t).font(.system(size: 13, weight: .semibold)).foregroundStyle(.tint).padding(.top, 8)
                case .bullet(let t):
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text("•")
                        inline(t).fixedSize(horizontal: false, vertical: true)
                    }.font(.system(size: 12))
                case .paragraph(let t): inline(t).font(.system(size: 12)).fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .textSelection(.enabled)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
