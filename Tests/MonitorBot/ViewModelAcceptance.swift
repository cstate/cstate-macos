import Foundation
@main struct ViewModelAcceptance {
 @MainActor static func main() async throws {
  let name="cstate-design-fixture-"+UUID().uuidString
  let defaults=UserDefaults(suiteName:name)!;defer{defaults.removePersistentDomain(forName:name)}
  let model=MonitorBotModel(defaults:defaults)
  let connection=MonitorBotConnection(name:"Static fixture",baseURL:URL(string:CommandLine.arguments[1])!,mode:.staticPage)
  model.connections=[connection];model.selectedID=connection.id
  await model.refresh();precondition(model.publicPage?.summaryStatus=="ok");let stamp=model.lastRefreshed;precondition(stamp != nil)
  await model.refresh();precondition(model.publicPage?.summaryStatus=="ok","A failed refresh must retain the last page");precondition(model.message != nil);precondition(model.lastRefreshed==stamp);precondition(!model.busy)
  model.connections[0].baseURL=URL(string:CommandLine.arguments[1]+"other/")!
  await model.refresh();precondition(model.publicPage==nil,"Changing connections must not display the old page");precondition(model.lastRefreshed==nil)
  print("Native view model: retained data and timestamp on failure; old data cleared when destination changes.")
 }
}
