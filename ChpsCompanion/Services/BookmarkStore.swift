import Foundation

/// Persistance des droits d'accès aux dossiers choisis par l'utilisateur (Security-Scoped Bookmarks).
enum BookmarkStore {
    enum BookmarkError: LocalizedError {
        case unreachable(String)

        var errorDescription: String? {
            switch self {
            case .unreachable(let path): "Dossier inaccessible : \(path). Choisis-le à nouveau."
            }
        }
    }

    static func save(_ url: URL, key: String, defaults: UserDefaults = .standard) throws {
        let data = try url.bookmarkData(options: [.withSecurityScope],
                                        includingResourceValuesForKeys: nil, relativeTo: nil)
        defaults.set(data, forKey: key)
    }

    /// Résout le marque-page et démarre l'accès sécurisé. Renouvelle le marque-page s'il est périmé.
    static func resolveAndAccess(key: String, defaults: UserDefaults = .standard) throws -> URL? {
        guard let data = defaults.data(forKey: key) else { return nil }
        var isStale = false
        let url = try URL(resolvingBookmarkData: data, options: [.withSecurityScope],
                          relativeTo: nil, bookmarkDataIsStale: &isStale)
        guard url.startAccessingSecurityScopedResource() else {
            throw BookmarkError.unreachable(url.path)
        }
        if isStale { try? save(url, key: key, defaults: defaults) }
        return url
    }

    static func remove(key: String, defaults: UserDefaults = .standard) {
        defaults.removeObject(forKey: key)
    }
}
