import AppKit
import Foundation

@main struct NavigationAcceptance {
    @MainActor static func main() async throws {
        let expected = [
            "monitors/api/enable": "Monitor enabled", "monitors/api/disable": "Monitor paused",
            "monitors/api/run": "Check run finished", "incidents": "Incident published",
            "incidents/report/resolve": "Incident resolved", "oncall/pages/page/acknowledge": "Page acknowledged",
            "oncall/pages/page/resolve": "Page resolved", "oncall/covers/cover/accept": "Cover accepted",
            "oncall/covers": "Cover request sent"
        ]
        for (route, title) in expected { precondition(MonitorBotFeedback.outcome(route: route, dryRun: false)?.title == title) }
        precondition(MonitorBotFeedback.outcome(route: "records/report", dryRun: false, title: "Update published")?.title == "Update published")
        precondition(MonitorBotFeedback.outcome(route: "unknown", dryRun: false) == nil)
        let dry = MonitorBotFeedback.outcome(route: "incidents", dryRun: true, title: "Incident published")!
        precondition(dry.dryRun && dry.title == "Dry run completed. Nothing was published.")
        precondition(CStateBackSwipePolicy.starts(precise: true, phase: .began, momentum: [], x: 10, y: 1))
        precondition(CStateBackSwipePolicy.starts(precise: true, phase: .changed, momentum: [], x: 10, y: 1))
        for phase: NSEvent.Phase in [[], .ended, .cancelled, .stationary] {
            precondition(!CStateBackSwipePolicy.starts(precise: true, phase: phase, momentum: [], x: 10, y: 1))
        }
        precondition(!CStateBackSwipePolicy.starts(precise: false, phase: .began, momentum: [], x: 10, y: 1))
        precondition(!CStateBackSwipePolicy.starts(precise: true, phase: .changed, momentum: .changed, x: 10, y: 1))
        precondition(!CStateBackSwipePolicy.starts(precise: true, phase: .began, momentum: [], x: 1, y: 10))
        precondition(!CStateBackSwipePolicy.starts(precise: true, phase: .began, momentum: [], x: -10, y: 1))
        precondition(!CStateBackSwipePolicy.starts(precise: true, phase: .began, momentum: [], x: 5, y: 5))
        precondition(CStateBackSwipePolicy.completes(amount: 1, cancelled: false))
        precondition(!CStateBackSwipePolicy.completes(amount: 0, cancelled: false))
        precondition(!CStateBackSwipePolicy.completes(amount: 1, cancelled: true))
        if CommandLine.arguments.count == 2 {
            let config = try JSONDecoder().decode([String:String].self, from: Data(contentsOf: URL(fileURLWithPath: CommandLine.arguments[1])))
            let endpoint = URL(string: config["api"]!)!
            precondition(["localhost", "127.0.0.1"].contains(endpoint.host!))
            let connection = MonitorBotConnection(name: "Disposable fixture", baseURL: endpoint, mode: .monitorbot)
            let client = MonitorBotClient(connection: connection, token: config["token"]!)
            let name = "cstate-navigation-tests-" + UUID().uuidString
            let defaults = UserDefaults(suiteName: name)!; defer { defaults.removePersistentDomain(forName: name) }
            let model = MonitorBotModel(defaults: defaults, client: client)
            model.connections = [connection]; model.selectedID = connection.id
            await model.refresh()
            let id = model.snapshot!.monitors.first!.id
            let paused = await model.mutate("monitors/" + id + "/disable")
            precondition(paused == .applied && model.feedback?.title == "Monitor paused" && model.message == nil)
            let enabled = await model.mutate("monitors/" + id + "/enable")
            precondition(enabled == .applied && model.feedback?.title == "Monitor enabled" && model.message == nil)
            print("Native feedback model: real loopback HTTP pause/enable roundtrips passed without Keychain access.")
        }
        print("Native navigation: action-specific feedback and dry-run truth; trackpad start/direction/vertical/momentum/wheel/cancel policies passed.")
    }
}
