import Foundation

struct ProviderConfig: Codable, Identifiable, Hashable {
    var id: String = UUID().uuidString
    var kind: ProviderKind
    var name: String
    var enabled = true
    /// Empty means "find the CLI for me".
    var executablePath = ""
}

struct FetchResult: Sendable {
    var plan: String?
    var groups: [LimitGroup]
}

enum ProviderFetcher {
    static func fetch(_ config: ProviderConfig) async throws -> FetchResult {
        switch config.kind {
        case .claude: try await ClaudeFetcher.fetch(config)
        case .antigravity: try await AntigravityFetcher.fetch(config)
        }
    }
}

private func parseDate(_ value: Any?) -> Date? {
    guard let string = value as? String, !string.isEmpty else { return nil }
    // Claude sends microseconds, which ISO8601DateFormatter rejects.
    let trimmed = string.replacingOccurrences(of: #"\.\d+"#, with: "", options: .regularExpression)
    guard let date = ISO8601DateFormatter().date(from: trimmed) else { return nil }
    // Antigravity reports the Unix epoch for a window that has not started.
    return date.timeIntervalSince1970 > 0 ? date : nil
}

// MARK: - Claude

enum ClaudeFetcher {
    private struct Credentials {
        var accessToken: String
        var expiresAt: Date
        var plan: String?
    }

    static func fetch(_ config: ProviderConfig) async throws -> FetchResult {
        let credentials = await loadCredentials()
        if let credentials, credentials.expiresAt > Date().addingTimeInterval(60) {
            if let result = try await fetchOverHTTP(credentials) { return result }
        }
        // Expired or rejected token: only Claude Code can renew its own sign-in, so ask it.
        return try await fetchThroughCLI(config, plan: credentials?.plan)
    }

    /// Claude Code keeps its sign-in in the login keychain on macOS, and in a file elsewhere.
    private static func loadCredentials() async -> Credentials? {
        var candidates: [Data] = []
        if let output = try? await ProcessRunner.run(
            URL(fileURLWithPath: "/usr/bin/security"),
            arguments: ["find-generic-password", "-s", "Claude Code-credentials", "-w"],
            timeout: 10), output.status == 0 {
            candidates.append(output.stdout)
        }
        let file = URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent(".claude/.credentials.json")
        if let data = try? Data(contentsOf: file) { candidates.append(data) }

        return candidates.compactMap { data -> Credentials? in
            guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let oauth = root["claudeAiOauth"] as? [String: Any],
                  let token = oauth["accessToken"] as? String, !token.isEmpty
            else { return nil }
            let expiresMs = (oauth["expiresAt"] as? NSNumber)?.doubleValue ?? 0
            return Credentials(
                accessToken: token,
                expiresAt: Date(timeIntervalSince1970: expiresMs / 1000),
                plan: (oauth["subscriptionType"] as? String)?.capitalized)
        }
        .max { $0.expiresAt < $1.expiresAt }
    }

    /// Returns nil when the token was rejected, so the caller can fall back to the CLI.
    private static func fetchOverHTTP(_ credentials: Credentials) async throws -> FetchResult? {
        var request = URLRequest(url: URL(string: "https://api.anthropic.com/api/oauth/usage")!)
        request.timeoutInterval = 20
        request.setValue("Bearer \(credentials.accessToken)", forHTTPHeaderField: "Authorization")
        request.setValue("oauth-2025-04-20", forHTTPHeaderField: "anthropic-beta")
        request.setValue("SubLimits/0.1", forHTTPHeaderField: "User-Agent")
        let (data, response) = try await URLSession.shared.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        if status == 401 || status == 403 { return nil }
        guard status == 200 else {
            throw FetchError(message: status == 429
                ? "Claude is rate limiting usage checks. Trying again later."
                : "Claude usage request failed (HTTP \(status)).")
        }
        guard let limits = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw FetchError(message: "Claude returned usage data that could not be read.")
        }
        return try result(from: limits, plan: credentials.plan)
    }

    /// The same request the Agent SDK sends: Claude Code answers from its own, renewed sign-in.
    private static func fetchThroughCLI(_ config: ProviderConfig, plan: String?) async throws -> FetchResult {
        guard let claude = await ExecutableFinder.find("claude", override: config.executablePath) else {
            throw FetchError(message: "Sign in with Claude Code to see limits (claude CLI not found).")
        }
        let request = #"{"type":"control_request","request_id":"usage","request":{"subtype":"get_usage"}}"# + "\n"
        let output = try await ProcessRunner.run(
            claude,
            arguments: ["-p", "--input-format", "stream-json", "--output-format", "stream-json",
                        "--verbose", "--no-session-persistence",
                        // No user settings: the probe must not run the user's hooks or MCP servers.
                        "--setting-sources", ""],
            stdin: Data(request.utf8),
            timeout: 30,
            until: { controlResponse(in: $0) != nil })
        guard let response = controlResponse(in: output.stdout) else {
            throw FetchError(message: "Claude Code did not report limits. Open Claude Code and sign in.")
        }
        guard response["rate_limits_available"] as? Bool == true,
              let limits = response["rate_limits"] as? [String: Any]
        else {
            throw FetchError(message: "This Claude sign-in has no subscription limits.")
        }
        return try result(from: limits, plan: (response["subscription_type"] as? String)?.capitalized ?? plan)
    }

    private static func controlResponse(in data: Data) -> [String: Any]? {
        for line in data.split(separator: UInt8(ascii: "\n")) {
            guard let object = try? JSONSerialization.jsonObject(with: line) as? [String: Any],
                  object["type"] as? String == "control_response",
                  let envelope = object["response"] as? [String: Any]
            else { continue }
            return envelope["response"] as? [String: Any] ?? [:]
        }
        return nil
    }

    private static func window(_ value: Any?) -> UsageWindow? {
        guard let raw = value as? [String: Any],
              let used = (raw["utilization_precise"] as? NSNumber ?? raw["utilization"] as? NSNumber)?.doubleValue
        else { return nil }
        return UsageWindow(usedPercent: used, resetsAt: parseDate(raw["resets_at"]))
    }

    private static func result(from limits: [String: Any], plan: String?) throws -> FetchResult {
        let session = window(limits["five_hour"])
        let weekly = window(limits["seven_day"])
        guard session != nil || weekly != nil else {
            throw FetchError(message: "This Claude sign-in has no subscription limits.")
        }
        // Model-scoped weekly allowances, such as a separate cap for one model.
        var extras: [NamedWindow] = []
        for entry in limits["limits"] as? [[String: Any]] ?? [] where entry["kind"] as? String == "weekly_scoped" {
            guard let scope = entry["scope"] as? [String: Any],
                  let model = scope["model"] as? [String: Any],
                  let name = model["display_name"] as? String,
                  let used = (entry["percent_precise"] as? NSNumber ?? entry["percent"] as? NSNumber)?.doubleValue
            else { continue }
            extras.append(NamedWindow(
                name: "Weekly · \(name)",
                window: UsageWindow(usedPercent: used, resetsAt: parseDate(entry["resets_at"]))))
        }
        return FetchResult(plan: plan, groups: [
            LimitGroup(id: "claude", name: "Claude", session: session, weekly: weekly, extras: extras),
        ])
    }
}

// MARK: - Antigravity

enum AntigravityFetcher {
    static func fetch(_ config: ProviderConfig) async throws -> FetchResult {
        guard let agy = await ExecutableFinder.find("agy", override: config.executablePath) else {
            throw FetchError(message: "Antigravity CLI (agy) not found. Set its path in Settings.")
        }
        do {
            return try await read(agy)
        } catch {
            // Reads fail now and then, apparently while other agy sessions are running; one retry
            // usually succeeds.
            try await Task.sleep(for: .seconds(3))
            return try await read(agy)
        }
    }

    private static func read(_ agy: URL) async throws -> FetchResult {
        let output = try await ProcessRunner.run(agy, arguments: ["usage", "--json"], timeout: 30)
        let stderr = String(data: output.stderr, encoding: .utf8) ?? ""
        guard output.status == 0 else {
            DiagnosticsLog.write("agy usage exited \(output.status): \(stderr.suffix(2000))")
            if stderr.range(of: "please sign in", options: .caseInsensitive) != nil {
                throw FetchError(message: "Sign in to Antigravity with Google to see limits.")
            }
            if stderr.contains(#"unexpected argument "usage""#) {
                throw FetchError(message: "Update Antigravity to 1.5.22 or newer to see limits.")
            }
            throw FetchError(message: "Could not read Antigravity limits (\(reason(output.status, stderr))).")
        }
        guard let root = try? JSONSerialization.jsonObject(with: output.stdout) as? [String: Any],
              root["status"] as? String == "SUCCESS",
              let command = root["command"] as? [String: Any],
              let data = command["data"] as? [String: Any],
              let rawGroups = data["groups"] as? [[String: Any]]
        else {
            DiagnosticsLog.write("agy usage returned unreadable output: \(String(decoding: output.stdout.prefix(2000), as: UTF8.self))")
            throw FetchError(message: "Antigravity returned limits that could not be read.")
        }

        var groups: [LimitGroup] = []
        for (index, raw) in rawGroups.enumerated() {
            let name = (raw["name"] as? String)?.trimmingCharacters(in: .whitespaces) ?? ""
            var group = LimitGroup(id: "group-\(index)", name: name.isEmpty ? "Antigravity" : name)
            for bucket in raw["buckets"] as? [[String: Any]] ?? [] {
                guard let fraction = (bucket["remaining_fraction"] as? NSNumber)?.doubleValue,
                      fraction.isFinite
                else { continue }
                let window = UsageWindow(
                    usedPercent: (1 - fraction) * 100, resetsAt: parseDate(bucket["reset_time"]))
                switch bucket["window"] as? String {
                case "5h": group.session = window
                case "weekly": group.weekly = window
                default:
                    group.extras.append(NamedWindow(name: bucket["name"] as? String ?? "Quota", window: window))
                }
            }
            if group.session != nil || group.weekly != nil || !group.extras.isEmpty { groups.append(group) }
        }
        guard !groups.isEmpty else {
            throw FetchError(message: "Antigravity did not return usable quota information.")
        }
        return FetchResult(plan: nil, groups: groups)
    }

    /// The last line of agy's error output, or how the process ended.
    private static func reason(_ status: Int32, _ stderr: String) -> String {
        if status == SIGTERM { return "timed out" }
        let line = stderr.split(separator: "\n").last { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
        return line.map { String($0.prefix(120)) } ?? "exit \(status)"
    }
}

/// Failure details for debugging, in ~/Library/Logs/SubLimits.log.
enum DiagnosticsLog {
    static func write(_ message: String) {
        let url = URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Logs/SubLimits.log")
        let line = "\(Date().formatted(.iso8601)) \(message)\n"
        if let handle = try? FileHandle(forWritingTo: url) {
            defer { try? handle.close() }
            // Keep the log small: start over past 1 MB.
            if (try? handle.seekToEnd()) ?? 0 > 1_000_000 { try? handle.truncate(atOffset: 0) }
            try? handle.write(contentsOf: Data(line.utf8))
        } else {
            try? Data(line.utf8).write(to: url)
        }
    }
}
