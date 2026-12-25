import AppKit
import MDCore

// What the sidebar's commands do. Anything that touches the disk goes through
// `fileSystem.run`, so a slow or absent drive costs a message, never a frozen window.

extension SidebarViewController {

    // MARK: - Containers

    @objc public func newContainer() {
        guard let name = TextPrompt.ask(title: "New Container", message: "Name this container.",
                                        initial: "Notes") else { return }
        store.createContainer(named: name)
        reload()
    }

    @objc func renameClicked() {
        guard let container = clickedContainer,
              let name = TextPrompt.ask(title: "Rename Container", message: "New name.",
                                        initial: container.name) else { return }
        store.rename(container.id, to: name)
        reload()
    }

    @objc func deleteClicked() {
        guard let container = clickedContainer else { return }
        let count = container.paths.count
        // Say what it does, and what it does NOT do.
        let detail = count == 0
            ? "The container is empty."
            : "\(count) file\(count == 1 ? "" : "s") will be removed from it. "
              + "The files themselves are not deleted from disk."
        guard Confirm.ask(title: "Delete \u{201C}\(container.name)\u{201D}?", message: detail,
                          confirmTitle: "Delete Container") else { return }
        store.deleteContainer(container.id)
        reload()
        onSelect?(nil)
    }

    @objc func removeAllFilesClicked() {
        guard let container = clickedContainer, !container.paths.isEmpty else { return }
        guard Confirm.ask(title: "Remove all files from \u{201C}\(container.name)\u{201D}?",
                          message: "The container is kept. The files are not deleted from disk.",
                          confirmTitle: "Remove All") else { return }
        container.urls.forEach { store.remove($0, from: container.id) }
        reload()
        onSelect?(nil)
    }

    /// REQ-1771 — removes every container and every file reference. Never touches disk
    /// (REQ-106), which is exactly what the confirmation has to say.
    @objc public func removeAllContainers() {
        let containers = store.containers
        guard !containers.isEmpty else { return }
        let files = containers.reduce(0) { $0 + $1.paths.count }
        guard Confirm.ask(
            title: "Remove all containers?",
            message: """
                \(containers.count) container\(containers.count == 1 ? "" : "s") and \(files) \
                file reference\(files == 1 ? "" : "s") will be removed from MDWatch.

                No files are deleted. Everything stays exactly where it is on disk.
                """,
            confirmTitle: "Remove All") else { return }
        containers.forEach { store.deleteContainer($0.id) }
        reload()
        onSelect?(nil)
    }

    /// REQ-1750 — one container per agent folder.
    @objc public func importAgentFolder() {
        guard let root = dialogs.pickFolder(
            prompt: "Choose a folder of agents — each subfolder becomes a container.")
        else { return }

        fileSystem.run({ [fileSystem] in FolderImport.scan(root, using: fileSystem) }) { [weak self] result in
            guard let self else { return }
            guard case .success(let agents) = result, !agents.isEmpty else {
                self.dialogs.presentError("""
                    No Markdown found in:
                    \(root.path)

                    Point at a folder whose subfolders hold .md files — an agents directory — \
                    or at a single agent's own folder.
                    """)
                return
            }
            let added = self.store.importAgents(agents)
            self.reload()
            if added.files == 0 && added.containers == 0 {
                self.dialogs.presentError("Everything in that folder is already tracked.")
            }
        }
    }

    // MARK: - Adding and removing files

    @objc func addFilesToClicked() {
        guard let container = clickedContainer else { return }
        addFiles(to: container.id)
    }

    /// Also used by the File menu — targets the first container when none is clicked.
    @discardableResult
    public func addFiles(to id: UUID? = nil) -> Bool {
        guard let target = id ?? store.containers.first?.id else {
            newContainer()
            return false
        }
        let picked = dialogs.pickFiles(allowedExtensions: FileTypes.markdown)
        guard !picked.isEmpty, store.add(picked, to: target) > 0 else { return false }
        reload()
        return true
    }

    // MARK: - Greyed rows and the "always open here" switch

    public func addNeighbours(_ urls: [URL], to containerID: UUID) {
        guard store.add(urls, to: containerID) > 0 else { return }
        reload()        // keeps the highlight on the document that is open, not on what was added
    }

    @objc func addClickedNeighbours() {
        let nodes = clickedNeighbours
        guard let containerID = nodes.first?.containerID else { return }
        addNeighbours(nodes.filter { $0.containerID == containerID }.map(\.url), to: containerID)
    }

    /// The `+` on a greyed row.
    @objc func addNeighbourButton(_ sender: NSButton) {
        guard let path = sender.identifier?.rawValue else { return }
        let url = URL.file(path)
        guard let container = store.containers.first(where: { c in
            tree.neighbourNodes(for: c).contains { $0.url == url }
        }) else { return }
        addNeighbours([url], to: container.id)
    }

    /// The pin on a container's header.
    @objc func toggleAlwaysOpenHere(_ sender: NSButton) {
        guard let id = sender.identifier.flatMap({ UUID(uuidString: $0.rawValue) }),
              let container = store.container(id),
              let folder = Neighbours.folders(of: container).first else { return }
        store.setBound(!container.folders.contains(folder), folder: folder, to: id)
        reload()
    }

    @objc func toggleAlwaysOpenHereMenu(_ sender: NSMenuItem) {
        guard let folder = sender.representedObject as? String, let container = clickedContainer else { return }
        store.setBound(sender.state == .off, folder: folder, to: container.id)
        reload()
    }

    @objc func addPreviewToContainer(_ sender: NSMenuItem) {
        guard let pair = sender.representedObject as? [String], pair.count == 2,
              let id = UUID(uuidString: pair[1]) else { return }
        addNeighbours([URL.file(pair[0])], to: id)
    }

    @objc func newContainerFromPreview() {
        guard let url = (clickedItem as? PreviewNode)?.url else { return }
        let folder = url.deletingLastPathComponent()
        let container = store.createContainer(named: folder.lastPathComponent)
        if settings.bindNewContainers { store.setBound(true, folder: folder.path, to: container.id) }
        addNeighbours([url], to: container.id)
    }

    @objc func removeClickedFile() {
        guard let node = clickedFile else { return }
        store.remove(node.url, from: node.containerID)
        reload()
        onSelect?(nil)
    }

    private var clickedURL: URL? {
        clickedFile?.url ?? (clickedItem as? NeighbourNode)?.url ?? (clickedItem as? PreviewNode)?.url
    }

    @objc func copyClickedPath() {
        guard let url = clickedURL else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(url.path, forType: .string)
    }

    @objc func revealClickedFile() {
        guard let url = clickedURL else { return }
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }

    // MARK: - REQ-117 — delete from disk

    @objc func deleteClickedFileFromDisk() {
        guard let node = clickedFile else { return }
        deleteFromDisk(node.url, in: node.containerID)
    }

    /// Deletes the file itself, not just the reference — the one action here that destroys
    /// data, so the confirmation says which of two very different things will happen.
    func deleteFromDisk(_ url: URL, in containerID: UUID) {
        fileSystem.run({ [fileSystem] in (fileSystem.exists(url), fileSystem.hasTrash(for: url)) }) { [weak self] result in
            guard let self else { return }
            guard case .success(let (exists, recoverable)) = result else {
                self.dialogs.presentError("Could not reach:\n\(url.path)")
                return
            }
            guard exists else { self.forget(url, in: containerID); return }

            let name = url.lastPathComponent
            let message = recoverable
                ? "\(url.path)\n\nIt goes to the Trash, so you can put it back."
                : "\(url.path)\n\nThis drive has no Trash, so the file is deleted PERMANENTLY. "
                  + "It cannot be recovered from this Mac."
            guard Confirm.ask(title: recoverable ? "Move \u{201C}\(name)\u{201D} to the Trash?"
                                                 : "Permanently delete \u{201C}\(name)\u{201D}?",
                              message: message,
                              confirmTitle: recoverable ? "Move to Trash" : "Delete Permanently")
            else { return }

            self.fileSystem.run({ [fileSystem = self.fileSystem] in try fileSystem.delete(url) }) { [weak self] result in
                guard let self else { return }
                if case .failure(let error) = result {
                    self.dialogs.presentError("Could not delete:\n\(url.path)\n\n\(error.localizedDescription)")
                    return
                }
                self.forget(url, in: containerID)
            }
        }
    }

    /// Drops a file that is no longer there from its container and from the screen.
    private func forget(_ url: URL, in containerID: UUID) {
        store.remove(url, from: containerID)
        status.forget(url)
        reload()
        onSelect?(nil)
    }

    // MARK: - REQ-116 — rename
    //
    // A modal prompt, not inline editing. Inline was tried three times and broke the
    // sidebar every time: while a field editor is open AppKit consumes the next click.

    @objc func renameClickedFile() {
        guard let node = clickedFile else { return }
        beginRenaming(node.url, in: node.containerID)
    }

    func beginRenaming(_ url: URL, in containerID: UUID) {
        guard let typed = TextPrompt.ask(title: "Rename file", message: url.path,
                                         initial: RenameFile.editableTitle(for: url))
        else { return }
        rename(url, to: typed, in: containerID)
    }

    /// Renames the file on disk and in its container. `then` gets the new location.
    public func rename(_ url: URL, to typed: String, in containerID: UUID, then: ((URL) -> Void)? = nil) {
        fileSystem.run({ [fileSystem] () throws -> Result<URL, RenameFile.Failure> in
            let decided = RenameFile.destination(for: url, newName: typed, exists: fileSystem.exists)
            // Move first, then update the store. The other order leaves a container
            // pointing at a path that does not exist.
            if case .success(let destination) = decided { try fileSystem.move(url, to: destination) }
            return decided
        }) { [weak self] result in
            guard let self else { return }
            switch result {
            case .failure(let error):
                self.dialogs.presentError("Could not rename:\n\(error.localizedDescription)")
            case .success(.failure(.alreadyExists(let taken))):
                self.dialogs.presentError("There is already a file called \(taken.lastPathComponent) there.")
            case .success(.failure):
                return                                   // nothing changed
            case .success(.success(let destination)):
                self.status.forget(url)
                self.store.replacePath(url, with: destination, in: containerID)
                self.reload()
                if let then { then(destination) } else { self.select(destination) }
            }
        }
    }

    // MARK: - REQ-112 — new file

    /// Menu entry: works out which container to use, then defers to `createFile`.
    @objc public func newFile(_ sender: Any?) {
        let targetID: UUID
        if let clicked = clickedContainer { targetID = clicked.id }
        else if let first = store.containers.first?.id { targetID = first }
        else { targetID = store.createContainer(named: "Notes").id }
        createFile(in: targetID)
    }

    /// Name it first, then create it — the file only ever exists under the name asked for.
    func createFile(in targetID: UUID) {
        guard let title = TextPrompt.ask(title: "New Markdown file",
                                         message: "It will be created in \(settings.notesFolder.path)",
                                         initial: "Untitled") else { return }
        let folder = settings.notesFolder

        fileSystem.run({ [fileSystem] () throws -> Result<URL, NewFile.Failure> in
            try fileSystem.createDirectory(at: folder)
            let decided = NewFile.destination(title: title, in: folder, exists: fileSystem.exists)
            if case .success(let url) = decided {
                try fileSystem.write(NewFile.body(for: url.lastPathComponent),
                                     encoding: FileContents.utf8, to: url)
            }
            return decided
        }) { [weak self] result in
            guard let self else { return }
            switch result {
            case .failure(let error):
                self.dialogs.presentError("Could not create the file in:\n\(folder.path)\n\n\(error.localizedDescription)")
            case .success(.failure(let why)):
                self.dialogs.presentError(Self.message(for: why))
            case .success(.success(let url)):
                _ = self.store.add([url], to: targetID)
                self.reload()
                self.select(url)
            }
        }
    }

    private static func message(for failure: NewFile.Failure) -> String {
        switch failure {
        case .emptyName:             return "That name has nothing usable in it."
        case .unsafeName:            return "A file name cannot contain a path."
        case .alreadyExists(let u):  return "That file already exists:\n\(u.path)"
        case .couldNotCreate(let m): return m
        }
    }
}
