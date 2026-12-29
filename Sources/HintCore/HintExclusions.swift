import Foundation

/// What is never read, whatever folder it lies in.
public enum HintExclusions {
    /// By the name alone. Everything that begins with a dot too.
    public static func isClosed(folder name: String) -> Bool { name.hasPrefix(".") || folders.contains(name.precomposedStringWithCanonicalMapping.lowercased()) }

    /// Whether the file may be read: a text, and not one that keeps secrets or was written by this app.
    public static func isOpen(file name: String) -> Bool {
        let name = name.precomposedStringWithCanonicalMapping.lowercased()
        guard let dot = name.lastIndex(of: "."), extensions.contains(String(name[name.index(after: dot)...])) else { return false }
        if name.hasPrefix(".") || name == "hints.md" || (name.hasPrefix("transcript") && name.hasSuffix(".md")) { return false }
        if words(name).contains(where: { word in secretWords.contains(word) || secretBeginnings.contains { word.hasPrefix($0) } }) { return false }
        return !secrets.contains { name.contains($0) } && !name.hasPrefix("id_rsa") && !name.hasPrefix("id_ed25519")
    }

    static let extensions: Set<String> = ["md", "markdown", "txt"]
    static let folders: Set<String> = [
        "node_modules", "build", "dist", "deriveddata", "pods", "venv", "__pycache__", "library", "private", "secrets", "secret",
        "credentials", "keys", "ssh", "пароли", "ключи", "секреты", "доступы"
    ]
    /// Whole words only: a keyboard is no key.
    private static func words(_ name: String) -> [Substring] { name.split { !$0.isLetter && !$0.isNumber } }
    static let secretWords: Set<Substring> = ["key", "keys", "apikey", "apikeys", "ssh", "ключи", "доступы"]
    static let secretBeginnings = ["парол", "секрет", "токен"]
    // With only texts let in, `.pem`, `.kdbx` and the like are out by their extensions. This is for `server.key.txt`.
    static let secrets = ["password", "passwd", "secret", "token", "credential", ".env", ".pem", ".key", ".p12", ".pfx", ".kdbx", ".keychain"]
}
