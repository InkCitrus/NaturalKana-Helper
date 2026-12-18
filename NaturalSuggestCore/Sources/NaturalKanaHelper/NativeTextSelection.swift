#if os(macOS)
import AppKit
import ApplicationServices
import Darwin
import OSLog
import NaturalSuggestCore
import NaturalSuggestUI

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
    static func current(in field: FocusedField, logUnavailable: Bool = true) -> Self? {
        // WebKit and Chromium/Electron expose marker operations on either the editable element or its enclosing AXWebArea.
        // Stay within this field's ancestor chain up to AXWebArea/AXWindow; never search another window/document.
        var owners: [AXUIElement] = [], current: AXUIElement? = field.element
        for _ in 0..<32 {
            guard let element = current else { break }
            var roleRef: CFTypeRef?
            let role = AXUIElementCopyAttributeValue(element, kAXRoleAttribute as CFString, &roleRef) == .success ? (roleRef as? String) : nil
            if role == (kAXWindowRole as String) || role == (kAXApplicationRole as String) { break }
            owners.append(element)
            if role == "AXWebArea" { break }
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
        if logUnavailable { log.notice("Text marker selection unavailable") }
        return nil
    }
    private func parameter(_ name: String, _ value: CFTypeRef) -> CFTypeRef? {
        for owner in owners {
            var result: CFTypeRef?
            if AXUIElementCopyParameterizedAttributeValue(owner, name as CFString, value, &result) == .success, let result { return result }
        }
        return nil
    }
    var text: String? { parameter("AXStringForTextMarkerRange", range) as? String }
    private func rawBounds(for markerRange: CFTypeRef) -> NSRect? {
        guard let value = parameter("AXBoundsForTextMarkerRange", markerRange), CFGetTypeID(value) == AXValueGetTypeID() else { return nil }
        var rect = CGRect.zero
        guard AXValueGetValue(value as! AXValue, .cgRect, &rect), rect.height > 0, rect.height < PanelPlacement.maxTextAnchorHeight else { return nil }
        return NSRect(x: rect.minX, y: (NSScreen.screens.first?.frame.height ?? 0) - rect.maxY, width: rect.width, height: rect.height)
    }
    var bounds: NSRect? {
        if let rect = rawBounds(for: range) { return rect }
        guard let startFn = Markers.start, let endFn = Markers.end, let markerType = Markers.markerType else { return nil }
        let startMarker = startFn(range).takeRetainedValue()
        // Fallback for wrapped multi-line selections (>= 200pt tall) or collapsed carets whose full range returns empty bounds.
        if let next = parameter("AXNextTextMarkerForTextMarker", startMarker), CFGetTypeID(next) == markerType(), !CFEqual(next, startMarker),
           let step = Markers.range(startMarker, next), let rect = rawBounds(for: step) {
            return rect
        }
        let endMarker = endFn(range).takeRetainedValue()
        if let prev = parameter("AXPreviousTextMarkerForTextMarker", endMarker), CFGetTypeID(prev) == markerType(), !CFEqual(prev, endMarker),
           let step = Markers.range(prev, endMarker), let rect = rawBounds(for: step) {
            return rect
        }
        if let collapsed = Markers.range(startMarker, startMarker), let rect = rawBounds(for: collapsed) {
            return rect
        }
        return nil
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
        let rawParagraphText = paragraph.text
        var lower = start(paragraphRange).takeRetainedValue(), upper = end(paragraphRange).takeRetainedValue()
        // WebKit's AXParagraphTextMarkerRangeForTextMarker can land one unit inside a Typora soft break
        // (`<span>\n</span>`), dropping the first character after it or the last character before it.
        if let recovered = recoveredStart(from: lower, paragraphText: rawParagraphText) { lower = recovered }
        if let recovered = recoveredEnd(from: upper, paragraphText: rawParagraphText) { upper = recovered }
        guard let normalizedRange = Markers.range(lower, upper),
              let prefixRange = Markers.range(lower, caret),
              let whole = Self(field: field, owners: owners, range: normalizedRange).text,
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
    private func sameElement(_ first: CFTypeRef, _ second: CFTypeRef) -> Bool {
        guard let a = parameter("AXUIElementForTextMarker", first),
              let b = parameter("AXUIElementForTextMarker", second) else { return false }
        return CFEqual(a, b)
    }
    private func recoveredStart(from lower: CFTypeRef, paragraphText: String?) -> CFTypeRef? {
        guard let start = Markers.start, let rangeType = Markers.rangeType,
              let lineRange = parameter("AXLineTextMarkerRangeForTextMarker", lower),
              CFGetTypeID(lineRange) == rangeType() else { return nil }
        let lineStart = start(lineRange).takeRetainedValue()
        guard !CFEqual(lineStart, lower),
              let gapRange = Markers.range(lineStart, lower),
              let skipped = Self(field: field, owners: owners, range: gapRange).text,
              NativeParagraphDraft.shouldRecoverLeadingBoundary(paragraphText: paragraphText, skipped: skipped,
                                                                sameElement: sameElement(lineStart, lower)) else { return nil }
        return lineStart
    }
    private func recoveredEnd(from upper: CFTypeRef, paragraphText: String?) -> CFTypeRef? {
        guard let end = Markers.end, let rangeType = Markers.rangeType, let markerType = Markers.markerType,
              let lineRange = parameter("AXLineTextMarkerRangeForTextMarker", upper),
              CFGetTypeID(lineRange) == rangeType() else { return nil }
        let lineEnd = end(lineRange).takeRetainedValue()
        guard !CFEqual(upper, lineEnd),
              let lineGap = Markers.range(upper, lineEnd),
              let trailingLineText = Self(field: field, owners: owners, range: lineGap).text,
              let next = parameter("AXNextTextMarkerForTextMarker", upper),
              CFGetTypeID(next) == markerType(), !CFEqual(next, upper),
              let nextGap = Markers.range(upper, next),
              let nextStepText = Self(field: field, owners: owners, range: nextGap).text,
              NativeParagraphDraft.shouldRecoverTrailingBoundary(paragraphText: paragraphText, trailingLineText: trailingLineText,
                                                                 nextStepText: nextStepText, sameElement: sameElement(upper, next)) else { return nil }
        return next
    }
}
#endif
