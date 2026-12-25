import AppKit
import MDCore

// The right-click menu. Built fresh each time from what is under the pointer.

extension SidebarViewController {

    public func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()

        switch clickedItem {
        case let node as ContainerNode:
            let name = container(for: node)?.name ?? ""
            add(menu, "Add Files…", #selector(addFilesToClicked))
            add(menu, "New File…", #selector(newFile(_:)))
            add(menu, "New Container…", #selector(newContainer))
            add(menu, "Import Agent Folder…", #selector(importAgentFolder))
            menu.addItem(.separator())
            add(menu, "Expand All", #selector(expandAll))
            add(menu, "Collapse All", #selector(collapseAll))
            menu.addItem(.separator())
            for folder in container(for: node).map(Neighbours.folders(of:)) ?? [] {
                let item = NSMenuItem(title: "Always Open Files from \u{201C}\((folder as NSString).lastPathComponent)\u{201D} Here",
                                      action: #selector(toggleAlwaysOpenHereMenu(_:)), keyEquivalent: "")
                item.target = self
                item.representedObject = folder
                item.state = container(for: node)?.folders.contains(folder) == true ? .on : .off
                menu.addItem(item)
            }
            menu.addItem(.separator())
            add(menu, "Rename \"\(name)\"…", #selector(renameClicked))
            add(menu, "Remove All Files", #selector(removeAllFilesClicked))
            menu.addItem(.separator())
            add(menu, "Delete Container", #selector(deleteClicked))
            add(menu, "Remove All Containers…", #selector(removeAllContainers))

        case is NeighbourNode:
            let count = clickedNeighbours.count
            add(menu, count > 1 ? "Add \(count) Files to Container" : "Add to Container", #selector(addClickedNeighbours))
            add(menu, "Reveal in Finder", #selector(revealClickedFile))
            add(menu, "Copy Path", #selector(copyClickedPath))

        case let node as PreviewNode:
            for container in store.containers {
                let item = NSMenuItem(title: "Add to \u{201C}\(container.name)\u{201D}",
                                      action: #selector(addPreviewToContainer(_:)), keyEquivalent: "")
                item.target = self
                item.representedObject = [node.url.path, container.id.uuidString]
                menu.addItem(item)
            }
            add(menu, "New Container from Its Folder", #selector(newContainerFromPreview))

        case is ActionNode:
            add(menu, "Add Files…", #selector(addFilesToClicked))
            add(menu, "New File…", #selector(newFile(_:)))

        case is FileNode:
            add(menu, "Rename…", #selector(renameClickedFile))
            add(menu, "Remove from Container", #selector(removeClickedFile))
            add(menu, "Reveal in Finder", #selector(revealClickedFile))      // REQ-114
            add(menu, "Copy Path", #selector(copyClickedPath))               // REQ-1617
            menu.addItem(.separator())
            add(menu, "Delete File…", #selector(deleteClickedFileFromDisk))  // REQ-117

        default:
            add(menu, "New File…", #selector(newFile(_:)))
            add(menu, "New Container", #selector(newContainer))
            add(menu, "Import Agent Folder…", #selector(importAgentFolder))
            if !store.containers.isEmpty {
                menu.addItem(.separator())
                add(menu, "Expand All", #selector(expandAll))
                add(menu, "Collapse All", #selector(collapseAll))
                menu.addItem(.separator())
                add(menu, "Remove All Containers…", #selector(removeAllContainers))
            }
        }
    }

    private func add(_ menu: NSMenu, _ title: String, _ action: Selector) {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
        item.target = self
        menu.addItem(item)
    }
}
