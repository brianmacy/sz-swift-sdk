import Foundation

#if canImport(Sz)
internal import Sz
#else
internal import CSenzing
#endif

/// Maps native error codes to ``SzErrorKind`` through the runtime's category
/// API (`libSzError.h`), so the SDK carries no copy of the code table.
///
/// `SzError_getCategory` names a code's category; a name that is the
/// ``SzErrorKind/rawValue`` of a kind is that kind. A category this SDK does
/// not know (one a later runtime adds) maps to its nearest known ancestor,
/// following the parents `SzError_getCategories` lists, and to
/// ``SzErrorKind/general`` when none is known.
enum ErrorCategories {
    /// Category name to parent name (`nil` for the root), from the runtime.
    static let parents: [String: String?] = parse(String(cString: SzError_getCategories()))

    /// The kind of a native error code.
    static func kind(forErrorCode errorCode: Int64) -> SzErrorKind {
        kind(forCategory: String(cString: SzError_getCategory(errorCode)), parents: parents)
    }

    /// The kind of a category name: its own kind, else the nearest ancestor's
    /// in `parents`, else ``SzErrorKind/general``.
    static func kind(forCategory category: String, parents: [String: String?]) -> SzErrorKind {
        var name: String? = category
        var seen = Set<String>()
        while let current = name, seen.insert(current).inserted {
            if let kind = SzErrorKind(rawValue: current) {
                return kind
            }
            name = parents[current] ?? nil
        }
        return .general
    }

    /// Parses `{"categories":[{"name":...,"parent":...},...]}`; an
    /// unparsable document yields no parents (every unknown name is then
    /// ``SzErrorKind/general``).
    static func parse(_ json: String) -> [String: String?] {
        let root = try? JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any]
        let categories = root?["categories"] as? [[String: Any]] ?? []
        var parents: [String: String?] = [:]
        for category in categories {
            if let name = category["name"] as? String {
                parents[name] = category["parent"] as? String
            }
        }
        return parents
    }
}
