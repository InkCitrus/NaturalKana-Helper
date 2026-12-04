import Foundation

/// Maps a native paragraph and caret prefix to a local sentence, without global AX offsets.
public struct NativeParagraphDraft: Equatable, Sendable {
    public let draft: FieldDraft

    public static func make(paragraph: String, prefix: String) -> NativeParagraphDraft? {
        guard !paragraph.contains("\t"),
              !paragraph.trimmingCharacters(in: .whitespacesAndNewlines).contains(where: \.isNewline),
              paragraph.utf16.starts(with: prefix.utf16), paragraph.count <= 4000,
              case .success(let draft) = FieldDraft.make(value: paragraph, selection: NSRange(location: prefix.utf16.count, length: 0)) else { return nil }
        return Self(draft: draft)
    }

    /// WebKit's AXParagraphTextMarkerRangeForTextMarker can land one UTF-16 unit inside a
    /// soft-break span (e.g. Typora's `<span>\n</span>`), omitting the first character after the break.
    /// Recover it only when the line start stays inside the same AX element and exposes one non-newline character.
    public static func shouldRecoverLeadingBoundary(paragraphText: String?, skipped: String, sameElement: Bool) -> Bool {
        guard sameElement, paragraphText?.first?.isNewline != true,
              !skipped.isEmpty, !skipped.contains(where: \.isNewline) else { return false }
        return skipped.count == 1
    }

    /// Symmetric guard for the line immediately before a Typora soft-break span (`<span>\n</span>`),
    /// where WebKit's paragraph end marker can stop one character before the line break.
    public static func shouldRecoverTrailingBoundary(paragraphText: String?, trailingLineText: String, nextStepText: String, sameElement: Bool) -> Bool {
        guard sameElement, paragraphText?.last?.isNewline != true,
              !nextStepText.isEmpty, !nextStepText.contains(where: \.isNewline),
              nextStepText.count == 1 else { return false }
        var trimmed = Substring(trailingLineText)
        while let last = trimmed.last, last.isNewline { trimmed = trimmed.dropLast() }
        return trimmed == nextStepText
    }
}
