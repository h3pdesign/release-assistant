import SwiftUI

extension String {
    func escapedForShell() -> String {
        self.replacingOccurrences(of: "\"", with: "\\\"")
            .replacingOccurrences(of: "`", with: "\\`")
            .replacingOccurrences(of: "$", with: "\\$")
    }
}

extension Optional where Wrapped == ColorScheme {
    static var noneLiteral: ColorScheme? { nil }
}
