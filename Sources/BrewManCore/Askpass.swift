import Foundation

/// A `SUDO_ASKPASS` helper so casks that need `sudo` can ask for a password from a GUI app.
///
/// Homebrew adds `-A` to its `sudo` calls whenever `SUDO_ASKPASS` is set (see
/// `system_command.rb`). The helper shows a native dialog with a hidden field and prints the
/// answer to stdout, which only `sudo` reads. It never reaches Brew Man's output pipe or logs.
public enum Askpass {
    static let script = """
        #!/bin/bash
        # Written by Brew Man. Asks for the sudo password with a native dialog.
        exec /usr/bin/osascript - "${1:-Password:}" <<'APPLESCRIPT'
        on run argv
            tell current application to activate
            set reply to display dialog ("Brew Man needs your password to finish an install.\\n\\n" & item 1 of argv) default answer "" with hidden answer with title "Brew Man" with icon caution
            return text returned of reply
        end run
        APPLESCRIPT
        """

    /// Writes the helper (owner-only, executable) and returns its path.
    public static func install(in directory: URL = defaultDirectory) throws -> URL {
        try FileManager.default.createDirectory(
            at: directory, withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700])
        let url = directory.appending(path: "askpass.sh")
        try (script + "\n").write(to: url, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: url.path)
        return url
    }

    public static var defaultDirectory: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appending(path: "Library/Application Support/BrewMan")
    }
}
