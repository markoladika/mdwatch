import AppKit
import MDCore

// REQ-902, REQ-1751 — dragging files and folders onto the sidebar.

extension SidebarViewController {

    public func outlineView(_ v: NSOutlineView, validateDrop info: NSDraggingInfo,
                            proposedItem item: Any?,
                            proposedChildIndex index: Int) -> NSDragOperation {
        // Retarget onto the CONTAINER, so the highlight shows which one will receive the
        // files. Empty space is allowed too: it makes a container named after the drop.
        if let id = containerID(under: item), let container = store.container(id) {
            v.setDropItem(tree.node(for: container), dropChildIndex: NSOutlineViewDropOnItemIndex)
        }
        return .copy
    }

    public func outlineView(_ v: NSOutlineView, acceptDrop info: NSDraggingInfo,
                            item: Any?, childIndex index: Int) -> Bool {
        guard let dropped = info.draggingPasteboard
                .readObjects(forClasses: [NSURL.self], options: nil) as? [URL],
              !dropped.isEmpty else { return false }

        let targetID: UUID
        if let id = containerID(under: item) { targetID = id }
        else if let first = store.containers.first { targetID = first.id }
        else {
            // Nothing exists yet: name the container after what was dropped.
            let name = dropped.count == 1 ? dropped[0].deletingPathExtension().lastPathComponent : "Files"
            targetID = store.createContainer(named: name).id
        }

        // A dropped FOLDER is expanded to the Markdown inside it, one level. That reads
        // the disk, so the drop is accepted now and filled in a moment later.
        fileSystem.run({ [fileSystem] in FolderImport.flatten(dropped, using: fileSystem) }) { [weak self] result in
            guard let self else { return }
            guard case .success(let urls) = result, !urls.isEmpty else {
                self.dialogs.presentError("Nothing to add — that had no Markdown files in it.")
                return
            }
            let added = self.store.add(urls, to: targetID)
            self.reload()
            if added == 0 { self.dialogs.presentError("Already tracked — nothing new was added.") }
        }
        return true
    }

    private func containerID(under item: Any?) -> UUID? {
        switch item {
        case let n as ContainerNode: return n.id
        case let n as FileNode:      return n.containerID
        case let n as ActionNode:    return n.containerID
        default:                     return nil
        }
    }
}
