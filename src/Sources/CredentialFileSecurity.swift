import Foundation

/// Keeps credential storage under `~/.cli-proxy-api` private to the current user.
///
/// `Data.write(options: .atomic)` replaces the target with a brand-new file created
/// under the process umask (usually 0644), so any write of a credential file must
/// re-apply 0600 afterwards. The directory itself is kept at 0700 so that even the
/// brief window between the atomic rename and the chmod is not observable by other
/// local users.
enum CredentialFileSecurity {
    static let directoryPermissions = 0o700
    static let filePermissions = 0o600

    /// Creates `directoryURL` (if needed) and forces it to 0700.
    static func ensurePrivateDirectory(at directoryURL: URL, fileManager: FileManager = .default) throws {
        try fileManager.createDirectory(
            at: directoryURL,
            withIntermediateDirectories: true,
            attributes: [.posixPermissions: directoryPermissions]
        )
        try fileManager.setAttributes([.posixPermissions: directoryPermissions], ofItemAtPath: directoryURL.path)
    }

    /// Atomically writes `data` to `fileURL` and restricts it to 0600.
    static func writePrivately(_ data: Data, to fileURL: URL, fileManager: FileManager = .default) throws {
        try data.write(to: fileURL, options: .atomic)
        try fileManager.setAttributes([.posixPermissions: filePermissions], ofItemAtPath: fileURL.path)
    }

    /// Tightens the auth directory to 0700 and every regular file directly inside it to 0600.
    /// Repairs files that earlier VibeProxy versions (or other tools) left group/world-readable.
    static func tightenExistingPermissions(in directoryURL: URL, fileManager: FileManager = .default) {
        do {
            try ensurePrivateDirectory(at: directoryURL, fileManager: fileManager)
        } catch {
            NSLog("[CredentialFileSecurity] Failed to secure auth directory: %@", error.localizedDescription)
            return
        }

        guard let entries = try? fileManager.contentsOfDirectory(
            at: directoryURL,
            includingPropertiesForKeys: [.isRegularFileKey, .isSymbolicLinkKey],
            options: []
        ) else { return }

        for entry in entries {
            guard let values = try? entry.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey]),
                  values.isRegularFile == true,
                  values.isSymbolicLink != true else { continue }
            guard let attributes = try? fileManager.attributesOfItem(atPath: entry.path),
                  let mode = attributes[.posixPermissions] as? Int,
                  mode & 0o077 != 0 else { continue }
            try? fileManager.setAttributes([.posixPermissions: mode & 0o700], ofItemAtPath: entry.path)
        }
    }
}
