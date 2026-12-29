import AppKit

/// Standard commands follow the responder chain, so they act on the focused
/// window or text field rather than whichever controller installed a shortcut.
@MainActor
enum ApplicationMenu {
    static func install(target: AnyObject, settings: Selector, sendFile: Selector, floatingPanel: Selector, monitorBot:Selector?=nil, newIncident:Selector?=nil, newMonitor:Selector?=nil) {
        let main = NSMenu()

        func submenu(_ title: String) -> NSMenu {
            let item = main.addItem(withTitle: title, action: nil, keyEquivalent: "")
            let menu = NSMenu(title: title)
            item.submenu = menu
            return menu
        }
        @discardableResult
        func command(_ menu: NSMenu, _ title: String, _ action: Selector,
                     _ key: String = "", modifiers: NSEvent.ModifierFlags = .command,
                     target: AnyObject? = nil) -> NSMenuItem {
            let item = menu.addItem(withTitle: title, action: action, keyEquivalent: key)
            item.keyEquivalentModifierMask = modifiers
            item.target = target
            return item
        }

        func extra(_ item: NSMenuItem) { item.isHidden = true; item.allowsKeyEquivalentWhenHidden = true }

        let app = submenu("cState")
        command(app, "About cState", #selector(NSApplication.orderFrontStandardAboutPanel(_:)), target: NSApp)
        app.addItem(.separator())
        command(app, "Settings…", settings, ",", target: target)
        app.addItem(.separator())
        let servicesItem = app.addItem(withTitle: "Services", action: nil, keyEquivalent: "")
        let services = NSMenu(title: "Services")
        servicesItem.submenu = services
        NSApp.servicesMenu = services
        app.addItem(.separator())
        command(app, "Hide cState", #selector(NSApplication.hide(_:)), "h", target: NSApp)
        command(app, "Hide Others", #selector(NSApplication.hideOtherApplications(_:)), "h", modifiers: [.command, .option], target: NSApp)
        command(app, "Show All", #selector(NSApplication.unhideAllApplications(_:)), target: NSApp)
        app.addItem(.separator())
        command(app, "Quit cState", #selector(NSApplication.terminate(_:)), "q", target: NSApp)

        let file = submenu("File")
        if let newIncident {command(file,"New Incident…",newIncident,"n",target:target)}
        if let newMonitor {command(file,"New Monitor…",newMonitor,"n",modifiers:[.command,.shift],target:target)}
        if newIncident != nil || newMonitor != nil {file.addItem(.separator())}
        command(file, "Send File to iPhone…", sendFile, target: target)
        file.addItem(.separator())
        command(file, "Close Window", #selector(NSWindow.performClose(_:)), "w")

        let edit = submenu("Edit")
        command(edit, "Undo", Selector(("undo:")), "z")
        command(edit, "Redo", Selector(("redo:")), "z", modifiers: [.command, .shift])
        edit.addItem(.separator())
        command(edit, "Cut", #selector(NSText.cut(_:)), "x")
        command(edit, "Copy", #selector(NSText.copy(_:)), "c")
        command(edit, "Paste", #selector(NSText.paste(_:)), "v")
        command(edit, "Select All", #selector(NSText.selectAll(_:)), "a")
        edit.addItem(.separator())
        command(edit, "Find…", #selector(CSMacCommands.findInList(_:)), "f", target: CSMacCommands.shared)

        let view = submenu("View")
        command(view,"Toggle Sidebar",#selector(CSMacCommands.toggleSidebar(_:)),"s",target:CSMacCommands.shared)
        // The usual macOS shortcut works too, without a second row in the menu.
        extra(command(view,"Toggle Sidebar",#selector(CSMacCommands.toggleSidebar(_:)),"s",modifiers:[.command,.control],target:CSMacCommands.shared))
        view.addItem(.separator())
        command(view, "Refresh", #selector(CSMacCommands.refreshPane(_:)), "r", target: CSMacCommands.shared)
        view.addItem(.separator())
        command(view,"Increase Text Size",#selector(CStateTextSizeCommands.increase),"+",target:CStateTextSizeCommands.shared)
        extra(command(view,"Increase Text Size",#selector(CStateTextSizeCommands.increase),"=",target:CStateTextSizeCommands.shared))
        command(view,"Decrease Text Size",#selector(CStateTextSizeCommands.decrease),"-",target:CStateTextSizeCommands.shared)
        command(view,"Actual Text Size",#selector(CStateTextSizeCommands.reset),"0",target:CStateTextSizeCommands.shared)
        view.addItem(.separator())
        command(view, "Enter Full Screen", #selector(NSWindow.toggleFullScreen(_:)), "f", modifiers: [.command, .control])

        // Go: Command-1 to Command-9 open the panes, Command-[ goes back, Command-K opens Go to.
        CSMacCommands.shared.fill(submenu("Go"))

        let window = submenu("Window")
        command(window, "Minimize", #selector(NSWindow.performMiniaturize(_:)), "m")
        command(window, "Zoom", #selector(NSWindow.performZoom(_:)))
        window.addItem(.separator())
        if let monitorBot {command(window,"Open cState",monitorBot,target:target)}
        command(window, "Floating Panel", floatingPanel, target: target)
        window.addItem(.separator())
        command(window, "Bring All to Front", #selector(NSApplication.arrangeInFront(_:)), target: NSApp)
        NSApp.windowsMenu = window
        NSApp.mainMenu = main
    }
}

@MainActor
final class CStateTextSizeCommands:NSObject {
    static let shared=CStateTextSizeCommands()
    @objc func increase(){CSTextSize.set(CSTextSize.step+1)}
    @objc func decrease(){CSTextSize.set(CSTextSize.step-1)}
    @objc func reset(){CSTextSize.set(0)}
}
