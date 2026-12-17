import Foundation

/// Minimal .xlsx (Office Open XML) writer — no third-party dependencies. Builds the
/// package folder by hand and zips it with the system `zip` tool that ships with macOS.
struct XLSXSheet {
    enum Cell {
        case text(String)
        case number(Double)
        case header(String)
    }

    var name: String
    var rows: [[Cell]]
    var columnWidths: [Double] = []
}

enum XLSXWriter {
    enum WriteError: Error, LocalizedError {
        case zipFailed(String)
        var errorDescription: String? {
            switch self { case .zipFailed(let m): return "Could not build the Excel file (\(m))." }
        }
    }

    static func write(sheets: [XLSXSheet], to destination: URL) throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("xlsx-\(UUID().uuidString)")
        defer { try? fm.removeItem(at: root) }
        try fm.createDirectory(at: root.appendingPathComponent("_rels"), withIntermediateDirectories: true)
        try fm.createDirectory(at: root.appendingPathComponent("xl/_rels"), withIntermediateDirectories: true)
        try fm.createDirectory(at: root.appendingPathComponent("xl/worksheets"), withIntermediateDirectories: true)

        func put(_ path: String, _ content: String) throws {
            try content.write(to: root.appendingPathComponent(path), atomically: true, encoding: .utf8)
        }

        let header = #"<?xml version="1.0" encoding="UTF-8" standalone="yes"?>"# + "\n"

        var contentTypes = header + #"<Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types"><Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/><Default Extension="xml" ContentType="application/xml"/><Override PartName="/xl/workbook.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.sheet.main+xml"/><Override PartName="/xl/styles.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.styles+xml"/>"#
        for i in sheets.indices {
            contentTypes += #"<Override PartName="/xl/worksheets/sheet\#(i + 1).xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml"/>"#
        }
        contentTypes += "</Types>"
        try put("[Content_Types].xml", contentTypes)

        try put("_rels/.rels", header + #"<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships"><Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument" Target="xl/workbook.xml"/></Relationships>"#)

        var workbook = header + #"<workbook xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main" xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships"><sheets>"#
        var rels = header + #"<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">"#
        for (i, sheet) in sheets.enumerated() {
            workbook += #"<sheet name="\#(escape(sanitizedSheetName(sheet.name)))" sheetId="\#(i + 1)" r:id="rId\#(i + 1)"/>"#
            rels += #"<Relationship Id="rId\#(i + 1)" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/worksheet" Target="worksheets/sheet\#(i + 1).xml"/>"#
        }
        workbook += "</sheets></workbook>"
        rels += #"<Relationship Id="rId\#(sheets.count + 1)" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/styles" Target="styles.xml"/></Relationships>"#
        try put("xl/workbook.xml", workbook)
        try put("xl/_rels/workbook.xml.rels", rels)

        try put("xl/styles.xml", header + #"<styleSheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main"><fonts count="2"><font><sz val="11"/><name val="Calibri"/></font><font><b/><color rgb="FFFFFFFF"/><sz val="11"/><name val="Calibri"/></font></fonts><fills count="3"><fill><patternFill patternType="none"/></fill><fill><patternFill patternType="gray125"/></fill><fill><patternFill patternType="solid"><fgColor rgb="FF2F5D8A"/><bgColor indexed="64"/></patternFill></fill></fills><borders count="1"><border><left/><right/><top/><bottom/><diagonal/></border></borders><cellStyleXfs count="1"><xf numFmtId="0" fontId="0" fillId="0" borderId="0"/></cellStyleXfs><cellXfs count="2"><xf numFmtId="0" fontId="0" fillId="0" borderId="0" xfId="0"/><xf numFmtId="0" fontId="1" fillId="2" borderId="0" xfId="0" applyFont="1" applyFill="1"/></cellXfs></styleSheet>"#)

        for (i, sheet) in sheets.enumerated() {
            var xml = header + #"<worksheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main">"#
            if !sheet.columnWidths.isEmpty {
                xml += "<cols>"
                for (c, w) in sheet.columnWidths.enumerated() {
                    xml += #"<col min="\#(c + 1)" max="\#(c + 1)" width="\#(w)" customWidth="1"/>"#
                }
                xml += "</cols>"
            }
            xml += "<sheetData>"
            for (r, row) in sheet.rows.enumerated() {
                xml += #"<row r="\#(r + 1)">"#
                for (c, cell) in row.enumerated() {
                    let ref = "\(columnLetter(c))\(r + 1)"
                    switch cell {
                    case .text(let s):
                        xml += #"<c r="\#(ref)" t="inlineStr"><is><t xml:space="preserve">\#(escape(s))</t></is></c>"#
                    case .header(let s):
                        xml += #"<c r="\#(ref)" s="1" t="inlineStr"><is><t xml:space="preserve">\#(escape(s))</t></is></c>"#
                    case .number(let n):
                        xml += #"<c r="\#(ref)"><v>\#(n)</v></c>"#
                    }
                }
                xml += "</row>"
            }
            xml += "</sheetData></worksheet>"
            try put("xl/worksheets/sheet\(i + 1).xml", xml)
        }

        try? fm.removeItem(at: destination)
        let zip = Process()
        zip.executableURL = URL(fileURLWithPath: "/usr/bin/zip")
        zip.currentDirectoryURL = root
        zip.arguments = ["-q", "-X", "-D", "-r", destination.path, "[Content_Types].xml", "_rels", "xl"]
        let errPipe = Pipe()
        zip.standardError = errPipe
        zip.standardOutput = Pipe()
        try zip.run()
        zip.waitUntilExit()
        guard zip.terminationStatus == 0 else {
            let msg = String(data: errPipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? "exit \(zip.terminationStatus)"
            throw WriteError.zipFailed(msg.trimmingCharacters(in: .whitespacesAndNewlines))
        }
    }

    private static func columnLetter(_ index: Int) -> String {
        var n = index, result = ""
        repeat {
            result = String(UnicodeScalar(UInt8(65 + n % 26))) + result
            n = n / 26 - 1
        } while n >= 0
        return result
    }

    /// Excel sheet names: max 31 chars, none of : \ / ? * [ ]
    private static func sanitizedSheetName(_ name: String) -> String {
        let cleaned = name.filter { !":\\/?*[]".contains($0) }
        return String(cleaned.prefix(31))
    }

    /// XML-escape, and drop control characters that are illegal in XML 1.0.
    private static func escape(_ s: String) -> String {
        var out = ""
        for scalar in s.unicodeScalars {
            switch scalar {
            case "&": out += "&amp;"
            case "<": out += "&lt;"
            case ">": out += "&gt;"
            case "\"": out += "&quot;"
            case "\t", "\n", "\r": out.unicodeScalars.append(scalar)
            default:
                if scalar.value >= 0x20 { out.unicodeScalars.append(scalar) }
            }
        }
        return out
    }
}
