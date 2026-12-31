import Foundation

// English keys also serve as the fallback for unbundled tools and tests.
func tr(_ key: String) -> String {
    Bundle.main.localizedString(forKey: key, value: key, table: nil)
}
