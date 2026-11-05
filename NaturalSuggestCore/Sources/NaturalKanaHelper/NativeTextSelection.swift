#if os(macOS)
import AppKit
import ApplicationServices
import Darwin
import OSLog
import NaturalSuggestCore

/// Opaque DOM positions. AXValue and AXSelectedTextRange are different text streams
/// in Typora after rendered math; their numeric offsets must never be interchanged.
@MainActor struct NativeTextSelection {
    private static let log = Logger(subsystem: "com.inkorange.naturalkana.helper.standalone", category: "EditorSelection")
    let field: FocusedField
    private let owners: [AXUIElement]
    let range: CFTypeRef

    // These CF APIs exist on supported macOS releases, but older SDKs omit their
    // declarations. Resolve them optionally so missing marker support fails closed.
    @MainActor private enum Markers {
        typealias TypeID = @convention(c) () -> CFTypeID
        typealias Copy = @convention(c) (CFTypeRef) -> Unmanaged<CFTypeRef>
        typealias Create = @convention(c) (CFAllocator?, CFTypeRef, CFTypeRef) -> Unmanaged<CFTypeRef>
        static let handle = dlopen("/System/Library/Frameworks/ApplicationServices.framework/ApplicationServices", RTLD_LAZY)
        static let markerType = symbol("AXTextMarkerGetTypeID", TypeID.self)
        static let rangeType = symbol("AXTextMarkerRangeGetTypeID", TypeID.self)
        static let start = symbol("AXTextMarkerRangeCopyStartMarker", Copy.self)
        static let end = symbol("AXTextMarkerRangeCopyEndMarker", Copy.self)
        static let create = symbol("AXTextMarkerRangeCreate", Create.self)
        static func symbol<T>(_ name: String, _ type: T.Type) -> T? {
            guard let handle, let value = dlsym(handle, name) else { return nil }
            return unsafeBitCast(value, to: type)
        }
        static func range(_ start: CFTypeRef, _ end: CFTypeRef) -> CFTypeRef? {
            create?(nil, start, end).takeRetainedValue()
        }
    }
    static func current(in field: FocusedField) -> Self? {
        // WebKit exposes marker operations on either the editable element or its web area.
        // Stay within this field's ancestor chain; never search another window/document.
        var owners: [AXUIElement] = [], current: AXUIElement? = field.element
        for _ in 0..<6 {
            guard let element = current else { break }
            owners.append(element)
            var parent: CFTypeRef?
            guard AXUIElementCopyAttributeValue(element, kAXParentAttribute as CFString, &parent) == .success,
                  let parent, CFGetTypeID(parent) == AXUIElementGetTypeID() else { break }
            current = (parent as! AXUIElement)
        }
        guard let typeID = Markers.rangeType else { return nil }
        for owner in owners {
            var value: CFTypeRef?
            if AXUIElementCopyAttributeValue(owner, "AXSelectedTextMarkerRange" as CFString, &value) == .success,
               let value, CFGetTypeID(value) == typeID() { return Self(field: field, owners: owners, range: value) }
        }
        log.notice("Text marker selection unavailable"); return nil
    }
    private func parameter(_ name: String, _ value: CFTypeRef) -> CFTypeRef? {
        for owner in owners {
            var result: CFTypeRef?
            if AXUIElementCopyParameterizedAttributeValue(owner, name as CFString, value, &result) == .success, let result { return result }
        }
        return nil
    }
    var text: String? { parameter("AXStringForTextMarkerRange", range) as? String }
    var bounds: NSRect? {
        guard let value = parameter("AXBoundsForTextMarkerRange", range), CFGetTypeID(value) == AXValueGetTypeID() else { return nil }
        var rect = CGRect.zero
        guard AXValueGetValue(value as! AXValue, .cgRect, &rect), rect.height > 0, rect.height < 200 else { return nil }
        return NSRect(x: rect.minX, y: (NSScreen.screens.first?.frame.height ?? 0) - rect.maxY, width: rect.width, height: rect.height)
    }
    func select() -> Bool {
        for owner in owners {
            if AXUIElementSetAttributeValue(owner, "AXSelectedTextMarkerRange" as CFString, range) == .success { return true }
        }
        return false
    }
    /// Read and traverse local DOM positions without moving the visible caret at all.
    /// The caller still verifies a native copy after selecting the final sentence.
    func sentence() -> Self? {
        guard let start = Markers.start, let end = Markers.end else { Self.log.notice("Text marker CF APIs unavailable"); return nil }
        let caret = start(range).takeRetainedValue()
        guard let paragraphRange = parameter("AXParagraphTextMarkerRangeForTextMarker", caret),
              let typeID = Markers.rangeType, CFGetTypeID(paragraphRange) == typeID() else {
            Self.log.notice("Native paragraph marker unavailable"); return nil
        }
        let paragraph = Self(field: field, owners: owners, range: paragraphRange)
        let lower = start(paragraphRange).takeRetainedValue(), upper = end(paragraphRange).takeRetainedValue()
        guard let prefixRange = Markers.range(lower, caret), let whole = paragraph.text,
              let prefix = Self(field: field, owners: owners, range: prefixRange).text,
              whole.utf16.starts(with: prefix.utf16),
              let plan = NativeParagraphDraft.make(paragraph: whole, prefix: prefix) else {
            Self.log.notice("Native paragraph and caret text did not form a usable draft"); return nil
        }
        let caretOffset = prefix.utf16.count
        func marker(at offset: Int) -> CFTypeRef? {
            if offset == 0 { return lower }
            if offset == whole.utf16.count { return upper }
            if offset == caretOffset { return caret }
            let backwards = offset < caretOffset
            var current = caret, position = caretOffset
            let source = whole as NSString
            for _ in 0..<800 {
                guard !Task.isCancelled, field.isFocused,
                      let next = parameter(backwards ? "AXPreviousTextMarkerForTextMarker" : "AXNextTextMarkerForTextMarker", current),
                      let markerType = Markers.markerType, CFGetTypeID(next) == markerType(),
                      !CFEqual(next, current),
                      let step = Markers.range(backwards ? next : current, backwards ? current : next),
                      let text = Self(field: field, owners: owners, range: step).text else { return nil }
                let nextPosition = position + (backwards ? -text.utf16.count : text.utf16.count)
                guard nextPosition >= 0, nextPosition <= source.length,
                      backwards ? nextPosition >= offset : nextPosition <= offset else { return nil }
                let span = NSRange(location: min(position, nextPosition), length: abs(nextPosition - position))
                guard source.substring(with: span) == text else { return nil }
                if nextPosition == offset { return next }
                current = next; position = nextPosition
            }
            return nil
        }
        guard let from = marker(at: plan.draft.range.location), let to = marker(at: NSMaxRange(plan.draft.range)),
              let selection = Markers.range(from, to) else {
            Self.log.notice("Native sentence marker traversal did not match local text"); return nil
        }
        let result = Self(field: field, owners: owners, range: selection)
        return result.text == plan.draft.text ? result : nil
    }
}
#endif
