import SwiftUI

/// Chooses the synced folder. The main app syncs, and says here how that goes.
struct FolderSyncSection: View {
    @Environment(AppSettings.self) private var settings
    @Environment(MainAppLink.self) private var mainApp
    @State private var refusal: String?

    private var sync: MainAppStatus.FolderSync { mainApp.status.folderSync }

    var body: some View {
        Section {
            if let folder = settings.folderSyncFolder {
                LabeledContent {
                    Button("Change…", action: choose)
                    Button("Stop Syncing") {
                        refusal = nil
                        settings.folderSyncFolder = nil
                    }
                } label: {
                    SettingsRowTitle(.backupFolderSync, "Folder Sync")
                    Text((folder as NSString).abbreviatingWithTildeInPath)
                }
                if let refusal { warning(refusal) }
                // Keeps "last synced" true while the page stays open.
                TimelineView(.everyMinute) { _ in
                    if let problem = sync.problem {
                        warning(problem)
                    } else {
                        Text(sync.progress).foregroundStyle(.secondary)
                    }
                }
                if let update = sync.updateNotice { warning(update) }
                ForEach(sync.conflicts.enumerated(), id: \.offset) { _, conflict in warning(conflict) }
            } else {
                LabeledContent {
                    Button("Choose Folder…", action: choose)
                } label: {
                    SettingsRowTitle(.backupFolderSync, "Folder Sync")
                    Text(
                        """
                        Keeps your settings, quicklinks, aliases, shortcuts and more the same on your Macs. \
                        Notes and snippets are kept in this folder too. Another app has to sync the \
                        folder, and the files in it aren't encrypted.
                        """)
                }
                Label(
                    """
                    If the folder already has settings from another Mac, this Mac uses them instead of its \
                    own, and older clipboard history and AI chats may be deleted.
                    """,
                    systemImage: "info.circle"
                )
                .foregroundStyle(.secondary)
                if let refusal { warning(refusal) }
            }
        } header: {
            SettingsSectionHeader(.backupFolderSync)
        }
    }

    private func warning(_ message: String) -> some View {
        Label(message, systemImage: "exclamationmark.triangle.fill")
            .foregroundStyle(.orange)
    }

    private func choose() {
        let current = settings.folderSyncFolder.map { URL(filePath: $0, directoryHint: .isDirectory) }
        guard
            let url = FolderPicker.choose(
                message: String(localized: "Choose a folder that another app syncs between your Macs."),
                startingAt: current ?? FileManager.default.homeDirectoryForCurrentUser)
        else { return }
        refusal = settings.chooseFolderSyncFolder(url)
    }
}

extension AppSettings {
    /// Returns why the folder can't be used, and then keeps the current one.
    func chooseFolderSyncFolder(_ url: URL) -> String? {
        guard FolderSyncFolder(url: url).isAccessible else {
            return String(
                localized:
                    "Tinycast can't read and write files in “\(url.lastPathComponent)”. Choose another folder."
            )
        }
        folderSyncFolder = url.path
        return nil
    }
}

extension MainAppStatus.FolderSync {
    /// The last problem stays while the next sync tries again.
    var problem: String? {
        switch status {
        case .paused: String(localized: "The folder can't be found. Syncing resumes once it's back.")
        case .unwritable:
            String(localized: "Tinycast can't read or write the folder or its own data. It will try again.")
        case .synced, nil: nil
        }
    }
    var progress: String {
        guard case .synced(let date, let newerMacs) = status, !isSyncing else {
            return String(localized: "Syncing…")
        }
        let time = date.formatted(.relative(presentation: .named))
        return newerMacs.isEmpty
            ? String(localized: "Up to date · last synced \(time)")
            : String(localized: "Last synced \(time)")
    }

    var updateNotice: String? {
        guard case .synced(_, let macs) = status, !macs.isEmpty else { return nil }
        return String(localized: "Update Tinycast to get changes from \(macs.formatted(.list(type: .and))).")
    }
}
