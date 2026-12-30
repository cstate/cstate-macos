import AppKit
import SwiftUI

// The way through System Settings. macOS 27.3 hides the right for the pointer and the keyboard behind a plus button, a choice
// of two and five confirmations. This window stays over System Settings, shows each step, and says when macOS has it.

/// What one permission needs, in the words of this version of macOS.
struct RemoteGuide {
    enum Picture { case add, override, confirm, toggle(String) }
    struct Step: Identifiable { let id: Int, title: String, note: String?, picture: Picture }
    let title: String, page: String, steps: [Step], canMiss: Bool

    static func of(_ level: String) -> RemoteGuide {
        guard level == "control" else {
            return RemoteGuide(title: "Let your phone see this Mac", page: "Screen & System Audio Recording", steps: [
                Step(id: 1, title: "Turn on cState in the list", note: "If macOS wants to quit cState, choose Later.", picture: .toggle("cState")),
            ], canMiss: false)
        }
        if #available(macOS 27.3, *) {
            return RemoteGuide(title: "Let your phone click and type", page: RemoteApp.controlPage, steps: [
                Step(id: 1, title: "Press + and choose cState Remote", note: "It is under Recently Requested.", picture: .add),
                Step(id: 2, title: "Press Override System Protections", note: "With Choose Apps, your phone can use only the apps on a list.", picture: .override),
                Step(id: 3, title: "Press OK on each line, then Allow", note: "Scroll down to reach the last lines.", picture: .confirm),
            ], canMiss: true)
        }
        return RemoteGuide(title: "Let your phone click and type", page: RemoteApp.controlPage, steps: [
            Step(id: 1, title: "Turn on cState Remote in the list", note: nil, picture: .toggle("cState Remote")),
        ], canMiss: true)
    }
}

/// What macOS allows now. It asks every second while the window is open.
@MainActor final class RemoteState: ObservableObject {
    static let shared = RemoteState()
    @Published private(set) var look = false
    @Published private(set) var control = false
    /// The permission that the guide is about. Nil shows the overview.
    @Published var level: String?
    func has(_ level: String) -> Bool { level == "control" ? control : look }
    func check() async {
        let now = await Task.detached { (look: RemoteApp.shared.permissions["look"] as? Bool ?? false, control: RemotePermission.control) }.value
        if now.look != look { look = now.look }
        if now.control != control { control = now.control }
    }
}

enum RemoteMotion {
    static func ease(_ duration: Double) -> Animation { .timingCurve(0.23, 1, 0.32, 1, duration: duration) }
}

struct RemoteGuideView: View {
    let level: String
    @ObservedObject var state = RemoteState.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var body: some View {
        let guide = RemoteGuide.of(level), isDone = state.has(level)
        ZStack(alignment: .topLeading) {
            if isDone { done.transition(reduceMotion ? .opacity : .opacity.combined(with: .offset(y: 8))) }
            else { steps(guide).transition(.opacity) }
        }
        .animation(reduceMotion ? .easeOut(duration: 0.15) : RemoteMotion.ease(0.32), value: isDone)
    }

    private func steps(_ guide: RemoteGuide) -> some View {
        VStack(alignment: .leading, spacing: 18) {
            VStack(alignment: .leading, spacing: 6) {
                Text(guide.title).font(.system(size: 20, weight: .bold)).accessibilityAddTraits(.isHeader)
                Text("In System Settings, open Privacy & Security, then \(Text(guide.page).fontWeight(.semibold).foregroundColor(.primary)).").foregroundStyle(.secondary)
            }
            VStack(alignment: .leading, spacing: 16) {
                ForEach(guide.steps) { step in
                    HStack(alignment: .top, spacing: 12) {
                        // One step alone needs no number.
                        if guide.steps.count > 1 { Text("\(step.id)").font(.system(size: 13, weight: .bold)).monospacedDigit().foregroundStyle(RemoteColor.ink).frame(width: 24, height: 24).background(RemoteColor.orange, in: Circle()) }
                        VStack(alignment: .leading, spacing: 8) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(step.title).fontWeight(.semibold)
                                if let note = step.note { Text(note).foregroundStyle(.secondary) }
                            }.fixedSize(horizontal: false, vertical: true).padding(.top, guide.steps.count > 1 ? 4 : 0)
                            RemotePicture(picture: step.picture).accessibilityHidden(true)
                        }
                    }.accessibilityElement(children: .combine)
                }
            }
            HStack(spacing: 8) {
                Button("Open System Settings") { RemoteApp.shared.openPage(level) }.buttonStyle(RemoteButton())
                Button("Not now") { RemoteApp.shared.closeWindow() }.buttonStyle(RemoteButton(isQuiet: true))
            }
            if guide.canMiss {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Not in the list? Press Choose App…, then drag cState Remote from the Finder into that window.").foregroundStyle(.secondary)
                    Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([Bundle.main.bundleURL]) }.buttonStyle(RemoteButton(isQuiet: true))
                }
            }
        }
    }
    private var done: some View {
        VStack(alignment: .leading, spacing: 14) {
            RemoteCheck().stroke(RemoteColor.ink, style: StrokeStyle(lineWidth: 3, lineCap: .round, lineJoin: .round)).frame(width: 18, height: 14).frame(width: 44, height: 44).background(RemoteColor.orange, in: Circle())
            VStack(alignment: .leading, spacing: 6) {
                Text(level == "control" ? "Your phone can click and type" : "Your phone can see this Mac").font(.system(size: 20, weight: .bold)).accessibilityAddTraits(.isHeader)
                Text("Go back to cState on your phone. While it is connected, a panel here shows its name. Press \(RemoteHotKey.name) to stop at any time.").foregroundStyle(.secondary)
            }
            Button("Done") { RemoteApp.shared.closeWindow() }.buttonStyle(RemoteButton())
        }
    }
}

struct RemoteCheck: Shape {
    func path(in r: CGRect) -> Path { Path { $0.move(to: CGPoint(x: r.minX, y: r.midY)); $0.addLine(to: CGPoint(x: r.minX + r.width * 0.36, y: r.maxY)); $0.addLine(to: CGPoint(x: r.maxX, y: r.minY)) } }
}
private struct RemotePlus: Shape {
    func path(in r: CGRect) -> Path { Path { $0.move(to: CGPoint(x: r.midX, y: r.minY)); $0.addLine(to: CGPoint(x: r.midX, y: r.maxY)); $0.move(to: CGPoint(x: r.minX, y: r.midY)); $0.addLine(to: CGPoint(x: r.maxX, y: r.midY)) } }
}

/// A small drawing of the part of System Settings that the step is about. What to press is orange, all other parts are quiet.
private struct RemotePicture: View {
    let picture: RemoteGuide.Picture
    private let line = StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round)
    var body: some View {
        Group {
            switch picture {
            case .add:
                HStack(alignment: .bottom, spacing: 8) {
                    RemotePlus().stroke(RemoteColor.ink, style: line).frame(width: 10, height: 10).frame(width: 28, height: 24).background(RemoteColor.orange, in: RoundedRectangle(cornerRadius: 6))
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Recently Requested").font(.system(size: 11)).foregroundStyle(.secondary).padding(.leading, 8)
                        app("cState Remote").foregroundStyle(RemoteColor.ink).padding(.horizontal, 8).frame(maxWidth: .infinity, minHeight: 28, alignment: .leading).background(RemoteColor.orange, in: RoundedRectangle(cornerRadius: 6))
                        Text("Choose App…").font(.system(size: 12)).foregroundStyle(.secondary).padding(.leading, 8)
                    }.frame(width: 190).padding(.vertical, 8).padding(.horizontal, 4).background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 10))
                }
            case .override:
                HStack(spacing: 6) { key("Choose Apps", false); key("Override System Protections", true) }
            case .confirm:
                VStack(alignment: .leading, spacing: 6) {
                    ForEach([150.0, 118, 136], id: \.self) { width in
                        HStack { Capsule().fill(Color.primary.opacity(0.14)).frame(width: width, height: 6); Spacer(minLength: 8); key("OK", true) }
                    }
                    key("Allow System & App Protection Override", true).frame(maxWidth: .infinity, alignment: .trailing).padding(.top, 2)
                }
            case .toggle(let name):
                HStack { app(name); Spacer(minLength: 8); Capsule().fill(RemoteColor.orange).frame(width: 34, height: 20).overlay(alignment: .trailing) { Circle().fill(.white).padding(2) } }
            }
        }
        .padding(10).frame(maxWidth: .infinity, alignment: .leading).background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 14))
    }
    private func app(_ name: String) -> some View {
        HStack(spacing: 6) { Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 18, height: 18); Text(name).font(.system(size: 12, weight: .semibold)) }
    }
    private func key(_ title: String, _ isOn: Bool) -> some View {
        Text(title).font(.system(size: 11, weight: isOn ? .semibold : .regular)).lineLimit(1).foregroundStyle(isOn ? RemoteColor.ink : Color.secondary)
            .padding(.horizontal, 9).frame(minHeight: 22).background(isOn ? RemoteColor.orange : Color.primary.opacity(0.08), in: RoundedRectangle(cornerRadius: 6))
    }
}
