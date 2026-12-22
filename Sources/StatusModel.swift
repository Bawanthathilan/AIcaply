import Foundation

struct Service: Identifiable, Equatable {
    let id: String
    let name: String
    let status: String

    var problem: String? {
        switch status {
        case "operational": return nil
        case "under_maintenance": return "maintenance"
        case "degraded_performance": return "slow"
        case "partial_outage": return "partly down"
        case "major_outage": return "down"
        default: return "has a problem"
        }
    }

    /// "Claude API (api.anthropic.com)" is too long for the popover row.
    var shortName: String { name.components(separatedBy: " (").first ?? name }
}

@MainActor
final class StatusModel: ObservableObject {
    @Published var services: [Service] = []
    @Published var tracked: Set<String> = []
    @Published var failed = false

    private static let page = URL(string: "https://status.claude.com/api/v2/summary.json")!
    private static let usual = ["claude.ai", "Claude Console", "Claude API", "Claude Code", "Claude Cowork"]
    private var lastProblems: Set<String>?

    var problems: [Service] { services.filter { tracked.contains($0.id) && $0.problem != nil } }
    var trackedCount: Int { services.filter { tracked.contains($0.id) }.count }

    var summary: String {
        if services.isEmpty { return failed ? "Couldn't check" : "Checking" }
        if trackedCount == 0 { return "Not tracking any" }
        guard let first = problems.first, let problem = first.problem else {
            return failed ? "Couldn't check" : "All working"
        }
        return problems.count > 1 ? "\(problems.count) with problems" : "\(first.shortName) \(problem)"
    }

    func toggle(_ id: String) {
        if tracked.remove(id) == nil { tracked.insert(id) }
        lastProblems = Set(problems.map(\.id))
        UserDefaults.standard.set(Array(tracked), forKey: "tracked")
    }

    func refresh() {
        Task {
            let request = URLRequest(url: Self.page, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 15)
            guard let (data, _) = try? await URLSession.shared.data(for: request),
                  let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let raw = json["components"] as? [[String: Any]] else {
                failed = true
                return
            }
            failed = false
            apply(raw.compactMap {
                guard let id = $0["id"] as? String, let name = $0["name"] as? String,
                      let status = $0["status"] as? String else { return nil }
                return Service(id: id, name: name, status: status)
            })
        }
    }

    func apply(_ found: [Service]) {
        services = found
        if let saved = UserDefaults.standard.stringArray(forKey: "tracked") {
            tracked = Set(saved)
        } else {
            tracked = Set(found.filter { Self.usual.contains($0.shortName) }.map(\.id))
        }
        let current = Set(problems.map(\.id))
        // Only announce changes seen while running, not whatever was true at launch.
        if let last = lastProblems, last != current {
            if current.isEmpty {
                Notify.send("Claude is working again", "All the services you track are up.")
            } else if !current.subtracting(last).isEmpty {
                Notify.send("Claude has a problem", summary)
            }
        }
        lastProblems = current
    }
}
