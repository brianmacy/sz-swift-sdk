import Foundation

/// Splits one settings document into the v5 runtime and session tiers.
///
/// The v5 C API takes the RUNTIME groups (`PIPELINE`, ...) at
/// `SzEnvironment_init` and the SESSION groups (`SQL`, ...) at
/// `SzSession_open`; a group in the wrong tier is refused (SENZ9810). The
/// session groups are a closed list plus the cluster groups that `HYBRID` (or
/// `SQL.DEFAULT_HYBRID_CLUSTER`) names; every other group is a runtime group.
/// Group names compare case-insensitively.
struct SettingsTiers: Equatable {
    /// The settings for `SzEnvironment_init`.
    let runtime: String
    /// The settings for `SzSession_open`.
    let session: String

    /// The closed list of session groups.
    static let sessionGroups: Set<String> = ["SQL", "HYBRID", "DATA_ENCRYPTION", "ER", "LDR", "STORE"]

    /// Splits `settings`. A document that is not a JSON object goes to the
    /// runtime unchanged, so native reports why it is invalid.
    init(splitting settings: String) {
        guard let groups = try? JSONSerialization.jsonObject(with: Data(settings.utf8)) as? [String: Any],
            let tiers = try? Self.split(groups)
        else {
            runtime = settings
            session = "{}"
            return
        }
        (runtime, session) = tiers
    }

    /// The runtime and session groups of a parsed settings document.
    private static func split(_ groups: [String: Any]) throws -> (runtime: String, session: String) {
        let sessionNames = sessionGroups.union(clusterNames(groups))
        let sessionPart = groups.filter { sessionNames.contains($0.key.uppercased()) }
        let runtimePart = groups.filter { !sessionNames.contains($0.key.uppercased()) }
        return (try json(runtimePart), try json(sessionPart))
    }

    /// The cluster groups a `HYBRID` value or `SQL.DEFAULT_HYBRID_CLUSTER` names.
    private static func clusterNames(_ groups: [String: Any]) -> Set<String> {
        var names = Set<String>()
        for (group, value) in groups {
            guard let keys = value as? [String: Any] else {
                continue
            }
            switch group.uppercased() {
            case "HYBRID":
                names.formUnion(keys.values.compactMap { ($0 as? String)?.uppercased() })
            case "SQL":
                let cluster = keys.first { $0.key.uppercased() == "DEFAULT_HYBRID_CLUSTER" }?.value
                if let cluster = cluster as? String {
                    names.insert(cluster.uppercased())
                }
            default:
                break
            }
        }
        return names
    }

    private static func json(_ groups: [String: Any]) throws -> String {
        let data = try JSONSerialization.data(withJSONObject: groups, options: [.sortedKeys, .withoutEscapingSlashes])
        return String(decoding: data, as: UTF8.self)
    }
}
