import Foundation

/// A snippet is known by its path, so what the user attached to one has to follow its file.
@MainActor
struct SnippetRecordMove {
    let hotKeys: HotKeyManager
    let aliases: AliasStore
    let favorites: FavoritesStore
    let visibility: VisibilityStore
    let ranking: LauncherRankingStore

    /// `names` holds each file's new name by its old one; what else was in the folder stays behind.
    /// Repeating it changes nothing, so an interrupted move can run it again.
    func move(from source: URL, to destination: URL, names: [String: String]) {
        func renamed(_ id: StoredSnippet.ID) -> StoredSnippet.ID? {
            let folder = source.standardizedFileURL.path + "/"
            guard source.path != destination.path, id.hasPrefix(folder) else { return nil }
            guard let new = names[String(id.dropFirst(folder.count))] else { return nil }
            return destination.appending(path: new).standardizedFileURL.path
        }
        func renamed(key: String) -> String {
            StoredSnippet.id(fromEntryID: key).flatMap(renamed).map { StoredSnippet.entryIDPrefix + $0 }
                ?? key
        }

        for id in hotKeys.boundSnippetIDs {
            guard let new = renamed(id) else { continue }
            let binding = hotKeys.binding(for: .snippet(id: id))
            // Cleared first: the same keys can't be registered twice.
            hotKeys.setBinding(nil, for: .snippet(id: id))
            if let binding { hotKeys.setBinding(binding, for: .snippet(id: new)) }
        }
        for (key, alias) in aliases.aliases where renamed(key: key) != key {
            aliases.setAlias(alias, for: renamed(key: key))
            aliases.removeKeys([key])
        }
        let pinned = favorites.keys.map(renamed(key:))
        if pinned != favorites.keys {
            var seen = Set<String>()
            favorites.replace(keys: pinned.filter { seen.insert($0).inserted })
        }
        for key in visibility.hiddenItemKeys where renamed(key: key) != key {
            visibility.setItemVisible(false, forKey: renamed(key: key))
            visibility.setItemVisible(true, forKey: key)
        }
        let visits = Dictionary(
            ranking.visits.map { (renamed(key: $0.key), $0.value) },
            uniquingKeysWith: { $0.anchor > $1.anchor ? $0 : $1 })
        if visits != ranking.visits { ranking.replace(visits) }
    }

    /// The ranking is written in the background, and nothing repeats the move once its journal is gone.
    func settle() async { await ranking.flush() }
}
