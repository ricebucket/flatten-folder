import Foundation

/// FlattenCore's messages and report text come from its own string catalog
/// (Localizable.xcstrings), in the language the app runs in.
enum Localization {
    /// Where the text comes from. Tests bind this to one language's folder of the catalog
    /// (`en.lproj`, `zh-Hans.lproj`) to get that language whatever the Mac is set to.
    @TaskLocal static var bundle: Bundle?
}

/// `value` in the app's language.
func localized(_ value: String.LocalizationValue) -> String {
    String(localized: value, bundle: Localization.bundle ?? .module)
}
