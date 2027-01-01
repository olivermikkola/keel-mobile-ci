import Foundation

extension TaskFileEdit {
    var viewer: FileView.Kind? {
        guard proposal.snapshot.isLocalFiles, proposal.kind == .create || proposal.kind == .replace,
              decision != .discarded else { return nil }
        return FileView.kind(path: proposal.path, text: proposal.after)
    }
}

/// Freeze the displayed document and its approvals together. A local page can
/// use the same chat's saved assets and pending styles/scripts, never a future
/// revision of the selected page or a pending move/delete.
struct LocalResult: Identifiable {
    let id: UUID
    let path: String
    let document: String
    let edits: [ProposedFileEdit]
    var paths: [String] { Array(Set(edits.map(\.path))).sorted() }

    init?(_ record: TaskFileEdit, messages: [ChatMessage]) {
        guard record.viewer != nil else { return nil }
        let root = record.proposal
        id = root.id
        path = root.path
        let saved = TaskFileEdit.applied(in: messages).flatMap(TaskWorkspaceStore.operations(for:))
        var files: [String: String] = [:]
        for op in saved {
            switch op {
            case .write(let path, let text): files[path] = text
            case .delete(let path): files[path] = nil
            }
        }
        let pending = messages.compactMap(\.edit).filter {
            $0.decision == .pending && $0.proposal.snapshot.isLocalFiles &&
                ($0.proposal.kind == .create || $0.proposal.kind == .replace)
        }.map(\.proposal)
        var needed = Set<UUID>()
        if record.decision == .pending {
            guard let index = pending.firstIndex(where: { $0.id == root.id }) else { return nil }
            for edit in pending[...index] where edit.path == root.path { needed.insert(edit.id) }
            for edit in pending where ["css", "js"].contains((edit.path as NSString).pathExtension.lowercased()) {
                files[edit.path] = edit.after
            }
        }
        guard let page = FileView.document(path: root.path, text: root.after, read: { link in
            if record.decision == .pending, ["css", "js"].contains((link as NSString).pathExtension.lowercased()) {
                for edit in pending where edit.path == link { needed.insert(edit.id) }
            }
            return files[link]
        }) else { return nil }
        document = page
        edits = pending.filter { needed.contains($0.id) }
    }
}
