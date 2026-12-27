import AppKit

// REQ-1409 — standard macOS shortcuts, unmodified.
// Moved out of AppDelegate (main.swift:403) so the composition root stays wiring only.

public enum MainMenu {

    public struct Actions {
        public let addFiles: Selector
        public let save: Selector
        public let newContainer: Selector
        public let toggleSidebar: Selector
        public let settings: Selector
        public let sendToAgent: Selector
        public let zoomIn: Selector
        public let zoomOut: Selector
        public let zoomReset: Selector
        public let quickOpen: Selector
        public let goHome: Selector
        public let newFile: Selector
        public let openClipboard: Selector
        public let findMoved: Selector
        public let removeMissing: Selector
        public let machines: Selector
        public let reading: Reading
        public let target: AnyObject

        /// Finding, moving between files, and seeing what changed.
        public struct Reading {
            public let find, findNext, findPrevious, searchFiles, showChanges, back, forward: Selector
            public init(find: Selector, findNext: Selector, findPrevious: Selector, searchFiles: Selector,
                        showChanges: Selector, back: Selector, forward: Selector) {
                self.find = find; self.findNext = findNext; self.findPrevious = findPrevious
                self.searchFiles = searchFiles; self.showChanges = showChanges
                self.back = back; self.forward = forward
            }
        }

        public init(addFiles: Selector, save: Selector, newContainer: Selector,
                    toggleSidebar: Selector, settings: Selector, sendToAgent: Selector,
                    zoomIn: Selector, zoomOut: Selector, zoomReset: Selector,
                    quickOpen: Selector,
                    goHome: Selector,
                    newFile: Selector,
                    openClipboard: Selector,
                    findMoved: Selector,
                    removeMissing: Selector,
                    machines: Selector,
                    reading: Reading,
                    target: AnyObject) {
            self.reading = reading
            self.sendToAgent = sendToAgent
            self.zoomIn = zoomIn
            self.zoomOut = zoomOut
            self.zoomReset = zoomReset
            self.addFiles = addFiles
            self.save = save
            self.newContainer = newContainer
            self.toggleSidebar = toggleSidebar
            self.settings = settings
            self.quickOpen = quickOpen
            self.goHome = goHome
            self.newFile = newFile
            self.openClipboard = openClipboard
            self.findMoved = findMoved
            self.removeMissing = removeMissing
            self.machines = machines
            self.target = target
        }
    }

    public static func build(_ actions: Actions) -> NSMenu {
        let main = NSMenu()

        let appItem = NSMenuItem()
        main.addItem(appItem)
        let app = NSMenu()
        app.addItem(withTitle: "About MDWatch",
                    action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)),
                    keyEquivalent: "")
        app.addItem(.separator())
        let prefs = NSMenuItem(title: "Settings…", action: actions.settings, keyEquivalent: ",")
        prefs.target = actions.target
        app.addItem(prefs)
        app.addItem(.separator())
        app.addItem(withTitle: "Hide MDWatch",
                    action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        app.addItem(withTitle: "Quit MDWatch",
                    action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        appItem.submenu = app

        let fileItem = NSMenuItem()
        main.addItem(fileItem)
        let file = NSMenu(title: "File")
        let newF = NSMenuItem(title: "New File", action: actions.newFile, keyEquivalent: "n")
        newF.target = actions.target
        file.addItem(newF)
        let newC = NSMenuItem(title: "New Container…", action: actions.newContainer, keyEquivalent: "N")
        newC.keyEquivalentModifierMask = [.command, .shift]
        newC.target = actions.target
        file.addItem(newC)
        let home = NSMenuItem(title: "Home", action: actions.goHome, keyEquivalent: "H")
        home.keyEquivalentModifierMask = [.command, .shift]
        home.target = actions.target
        file.addItem(home)
        let quick = NSMenuItem(title: "Open Quickly…", action: actions.quickOpen, keyEquivalent: "k")
        quick.target = actions.target
        file.addItem(quick)
        let clip = NSMenuItem(title: "Open from Clipboard", action: actions.openClipboard, keyEquivalent: "O")
        clip.keyEquivalentModifierMask = [.command, .shift]
        clip.target = actions.target
        file.addItem(clip)
        file.addItem(.separator())
        let add = NSMenuItem(title: "Add Files…", action: actions.addFiles, keyEquivalent: "o")
        add.target = actions.target
        file.addItem(add)
        let save = NSMenuItem(title: "Save", action: actions.save, keyEquivalent: "s")
        save.target = actions.target
        file.addItem(save)
        file.addItem(.separator())
        // For rows marked ⚠︎: files that are no longer where their container says.
        let moved = NSMenuItem(title: "Find Moved Files", action: actions.findMoved, keyEquivalent: "")
        moved.target = actions.target
        file.addItem(moved)
        let drop = NSMenuItem(title: "Remove Missing Files…", action: actions.removeMissing, keyEquivalent: "")
        drop.target = actions.target
        file.addItem(drop)
        let machines = NSMenuItem(title: "Other Machines…", action: actions.machines, keyEquivalent: "")
        machines.target = actions.target
        file.addItem(machines)
        fileItem.submenu = file

        let editItem = NSMenuItem()
        main.addItem(editItem)
        let edit = NSMenu(title: "Edit")
        edit.addItem(withTitle: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
        edit.addItem(withTitle: "Redo", action: Selector(("redo:")), keyEquivalent: "Z")
        edit.addItem(.separator())
        edit.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: "Select All",
                     action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        edit.addItem(.separator())
        for (title, key, shift, action) in [("Find…", "f", false, actions.reading.find),
                                            ("Find Next", "g", false, actions.reading.findNext),
                                            ("Find Previous", "g", true, actions.reading.findPrevious),
                                            ("Search in Files…", "f", true, actions.reading.searchFiles)] {
            let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
            item.keyEquivalentModifierMask = shift ? [.command, .shift] : [.command]
            item.target = actions.target
            edit.addItem(item)
        }
        edit.addItem(.separator())
        // REQ-1609
        let send = NSMenuItem(title: "Send to Agent…", action: actions.sendToAgent,
                              keyEquivalent: "A")
        send.keyEquivalentModifierMask = [.command, .shift]
        send.target = actions.target
        edit.addItem(send)
        editItem.submenu = edit

        // REQ-1404 — sidebar toggle, standard shortcut.
        let viewItem = NSMenuItem()
        main.addItem(viewItem)
        let view = NSMenu(title: "View")
        let toggle = NSMenuItem(title: "Toggle Sidebar",
                                action: actions.toggleSidebar, keyEquivalent: "\\")
        toggle.target = actions.target
        view.addItem(toggle)
        view.addItem(.separator())
        // REQ-1506 — standard zoom shortcuts (REQ-1409).
        for (title, key, action) in [("Zoom In", "+", actions.zoomIn),
                                     ("Zoom Out", "-", actions.zoomOut),
                                     ("Actual Size", "0", actions.zoomReset)] {
            let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
            item.target = actions.target
            view.addItem(item)
        }
        view.addItem(.separator())
        let changed = NSMenuItem(title: "Show Changes", action: actions.reading.showChanges, keyEquivalent: "d")
        changed.keyEquivalentModifierMask = [.command, .shift]
        changed.target = actions.target
        view.addItem(changed)
        viewItem.submenu = view

        let goItem = NSMenuItem()
        main.addItem(goItem)
        let go = NSMenu(title: "Go")
        for (title, key, action) in [("Back", "[", actions.reading.back), ("Forward", "]", actions.reading.forward)] {
            let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
            item.target = actions.target
            go.addItem(item)
        }
        goItem.submenu = go

        return main
    }
}
