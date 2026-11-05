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
}
