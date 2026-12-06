import Foundation

/// A dotted version such as `1.2.3`, as written in `CFBundleShortVersionString` and in release tags (`v1.2.3`).
struct AppVersion: Comparable, CustomStringConvertible {
    /// The numeric parts, compared one by one. Trailing zeros are ignored, so `1.2` and `1.2.0` are the same version.
    let components: [Int]
    /// A tag with a suffix (`1.3.0-beta`) is older than the same version without one.
    let isPrerelease: Bool

    init?(_ string: String) {
        var text = string.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.hasPrefix("v") || text.hasPrefix("V") {
            text.removeFirst()
        }
        let parts = text.split(separator: "-", maxSplits: 1, omittingEmptySubsequences: false)
        let numbers = parts[0].split(separator: ".", omittingEmptySubsequences: false)
        guard !numbers.isEmpty else { return nil }
        var components: [Int] = []
        for number in numbers {
            // A component that isn't a plain number (`1.2b3`) can't be compared with anything.
            guard !number.isEmpty, number.allSatisfy({ $0.isASCII && $0.isNumber }), let value = Int(number) else { return nil }
            components.append(value)
        }
        self.components = components
        self.isPrerelease = parts.count > 1
    }

    var description: String {
        components.map(String.init).joined(separator: ".")
    }

    static func < (lhs: AppVersion, rhs: AppVersion) -> Bool {
        for index in 0..<max(lhs.components.count, rhs.components.count) {
            let left = index < lhs.components.count ? lhs.components[index] : 0
            let right = index < rhs.components.count ? rhs.components[index] : 0
            if left != right {
                return left < right
            }
        }
        return lhs.isPrerelease && !rhs.isPrerelease
    }

    /// Compared through `<` so that `1.2` and `1.2.0`, which sort as equal, are also equal here.
    static func == (lhs: AppVersion, rhs: AppVersion) -> Bool {
        !(lhs < rhs) && !(rhs < lhs)
    }
}
