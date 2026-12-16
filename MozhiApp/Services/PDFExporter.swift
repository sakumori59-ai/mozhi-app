import Foundation
import UIKit

/// Markdown → PDF export for her created files, using
/// UIGraphicsPDFRenderer with basic typesetting: headings,
/// paragraphs, bullets, checklists (rendered with ☐/☑), and
/// monospaced code blocks. A4 pages with margins; long content
/// flows across pages. The PDF lands beside the source file in
/// Documents/MozhiFiles/ so it shares like any other file.
enum PDFExporter {

    enum ExportError: LocalizedError {
        case emptyDocument
        var errorDescription: String? { "文件是空的，导出不了。" }
    }

    /// Exports `markdown` to `MozhiFiles/<baseName>.pdf` and
    /// returns the PDF URL. `baseName` is the source file name
    /// without extension.
    static func exportPDF(markdown: String, baseName: String,
                          into directory: URL) throws -> URL {
        let blocks = parseBlocks(markdown)
        guard !blocks.isEmpty else { throw ExportError.emptyDocument }

        let pageWidth: CGFloat = 595.2   // A4
        let pageHeight: CGFloat = 841.8
        let margin: CGFloat = 48
        let contentWidth = pageWidth - margin * 2
        let pageRect = CGRect(x: 0, y: 0, width: pageWidth, height: pageHeight)

        let renderer = UIGraphicsPDFRenderer(bounds: pageRect)
        let data = renderer.pdfData { context in
            var y: CGFloat = margin
            context.beginPage()
            for block in blocks {
                let (attributed, spacingBefore, spacingAfter) = render(block)
                let height = measure(attributed, width: contentWidth)
                if y + height > pageHeight - margin {
                    context.beginPage()
                    y = margin
                }
                y += spacingBefore
                attributed.draw(with: CGRect(x: margin, y: y,
                                             width: contentWidth, height: height),
                                options: [.usesLineFragmentOrigin], context: nil)
                y += height + spacingAfter
            }
        }

        let safeName = baseName.replacingOccurrences(of: "/", with: "-")
        let url = directory.appendingPathComponent(safeName + ".pdf")
        try data.write(to: url, options: .atomic)
        return url
    }

    // MARK: - Block parsing (mirrors FilePreviewView's blocks)

    private enum Block {
        case heading(level: Int, text: String)
        case paragraph(text: String)
        case bullet(text: String)
        case checklist(text: String, done: Bool)
        case code(text: String)
    }

    private static func parseBlocks(_ markdown: String) -> [Block] {
        var result: [Block] = []
        var inCode = false
        var codeLines: [String] = []
        for rawLine in markdown.components(separatedBy: "\n") {
            if rawLine.hasPrefix("```") {
                if inCode {
                    result.append(.code(text: codeLines.joined(separator: "\n")))
                    codeLines = []
                    inCode = false
                } else {
                    inCode = true
                }
                continue
            }
            if inCode {
                codeLines.append(rawLine)
                continue
            }
            let trimmed = rawLine.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty { continue }
            if trimmed.hasPrefix("- [ ]") {
                result.append(.checklist(text: String(trimmed.dropFirst(5)).trimmingCharacters(in: .whitespaces), done: false))
            } else if trimmed.hasPrefix("- [x]") || trimmed.hasPrefix("- [X]") {
                result.append(.checklist(text: String(trimmed.dropFirst(5)).trimmingCharacters(in: .whitespaces), done: true))
            } else if trimmed.hasPrefix("### ") {
                result.append(.heading(level: 3, text: String(trimmed.dropFirst(4))))
            } else if trimmed.hasPrefix("## ") {
                result.append(.heading(level: 2, text: String(trimmed.dropFirst(3))))
            } else if trimmed.hasPrefix("# ") {
                result.append(.heading(level: 1, text: String(trimmed.dropFirst(2))))
            } else if trimmed.hasPrefix("- ") || trimmed.hasPrefix("* ") {
                result.append(.bullet(text: String(trimmed.dropFirst(2))))
            } else {
                result.append(.paragraph(text: trimmed))
            }
        }
        if inCode {
            result.append(.code(text: codeLines.joined(separator: "\n")))
        }
        return result
    }

    // MARK: - Rendering

    private static func render(_ block: Block)
        -> (NSAttributedString, spacingBefore: CGFloat, spacingAfter: CGFloat) {
        let body = UIFont.systemFont(ofSize: 12)
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineSpacing = 4
        switch block {
        case .heading(let level, let text):
            let size: CGFloat = level == 1 ? 20 : level == 2 ? 16 : 13.5
            let font = UIFont.boldSystemFont(ofSize: size)
            return (styled(plainInline(text), font: font, style: paragraph),
                    level == 1 ? 6 : 12, 6)
        case .paragraph(let text):
            return (styled(plainInline(text), font: body, style: paragraph), 0, 6)
        case .bullet(let text):
            return (styled("•  " + plainInline(text), font: body, style: paragraph), 0, 3)
        case .checklist(let text, let done):
            let mark = done ? "☑  " : "☐  "
            let attributed = styled(mark + plainInline(text), font: body, style: paragraph)
            if done {
                let mutable = NSMutableAttributedString(attributedString: attributed)
                mutable.addAttribute(.strikethroughStyle,
                                     value: NSUnderlineStyle.single.rawValue,
                                     range: NSRange(location: 0, length: mutable.length))
                return (mutable, 0, 3)
            }
            return (attributed, 0, 3)
        case .code(let text):
            let font = UIFont.monospacedSystemFont(ofSize: 10.5, weight: .regular)
            return (styled(text, font: font, style: paragraph), 4, 8)
        }
    }

    private static func styled(_ text: String, font: UIFont,
                               style: NSParagraphStyle) -> NSAttributedString {
        NSAttributedString(string: text, attributes: [
            .font: font,
            .foregroundColor: UIColor.black,
            .paragraphStyle: style
        ])
    }

    /// Strips the common inline markers for print (bold/italic
    /// asterisks, backticks, link syntax keeps the label).
    private static func plainInline(_ text: String) -> String {
        var result = text
        result = result.replacingOccurrences(of: "**", with: "")
        result = result.replacingOccurrences(of: "`", with: "")
        if let regex = try? NSRegularExpression(pattern: #"\[([^\]]+)\]\(([^)]+)\)"#) {
            result = regex.stringByReplacingMatches(
                in: result, range: NSRange(location: 0, length: (result as NSString).length),
                withTemplate: "$1（$2）")
        }
        return result
    }

    private static func measure(_ attributed: NSAttributedString, width: CGFloat) -> CGFloat {
        let rect = attributed.boundingRect(
            with: CGSize(width: width, height: .greatestFiniteMagnitude),
            options: [.usesLineFragmentOrigin], context: nil)
        return ceil(rect.height)
    }
}

extension CreationTools {
    /// Exports one of her files to PDF beside the source and
    /// returns the PDF URL for sharing.
    func exportPDF(_ file: CreatedFile) throws -> URL {
        let markdown = try readFile(name: file.name)
        let base = (file.name as NSString).deletingPathExtension
        return try PDFExporter.exportPDF(markdown: markdown, baseName: base,
                                         into: filesDirectory)
    }
}
