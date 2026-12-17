import Foundation

/// Text shown on screen. The English sentence is also the translation key: to add a language,
/// put <lang>.lproj/Localizable.strings into the app's Resources; no code has to change.
func L(_ key: String.LocalizationValue) -> String { String(localized: key) }
