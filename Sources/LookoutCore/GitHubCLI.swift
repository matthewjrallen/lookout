import Foundation

public enum GitHubCLI {
    public static func detect(executable: (String) -> Bool = FileManager.default.isExecutableFile(atPath:)) -> String? {
        ["/opt/homebrew/bin/gh", "/usr/local/bin/gh", "/opt/local/bin/gh", "/usr/bin/gh"].first(where: executable)
    }

    public static func credential() async -> String? {
        guard let path = detect() else { return nil }
        // Never inherit debug logging, token overrides or a different GH_HOST.
        let result = await ProcessRunner.run(path, ["auth", "token", "--hostname", "github.com"],
            environment: ["HOME": NSHomeDirectory(), "PATH": "/usr/bin:/bin", "GH_PROMPT_DISABLED": "1"],
            timeout: 10, outputLimit: 4096)
        guard result.code == 0, !result.truncated else { return nil }
        return String(data: result.output, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
