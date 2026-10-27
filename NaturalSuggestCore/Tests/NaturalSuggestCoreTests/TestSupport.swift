@testable import NaturalSuggestCore

extension SuggestionSettings {
    /// Default settings with casual candidates turned on, for tests that check both register groups.
    static var bothRegisters: SuggestionSettings { var settings = SuggestionSettings(); settings.casualSuggestions = true; return settings }
}
