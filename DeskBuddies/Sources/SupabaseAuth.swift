import Foundation

/// Minimal Supabase client: an anonymous account per device (no email or
/// password) and calls to the room functions in supabase/setup.sql.
/// The session is kept in Application Support/DeskBuddies/auth.json.
final class SupabaseAuth {
    struct Session: Codable {
        var accessToken: String
        var refreshToken: String
        var expiresAt: Date
        var userId: String
    }

    enum Failure: LocalizedError {
        case server(String)
        var errorDescription: String? {
            if case .server(let m) = self { return m }
            return nil
        }
    }

    let baseURL: String
    let key: String
    private var session: Session?

    init(projectURL: String, key: String) {
        var base = projectURL.trimmingCharacters(in: .whitespacesAndNewlines)
        while base.hasSuffix("/") { base.removeLast() }
        baseURL = base
        self.key = key.trimmingCharacters(in: .whitespacesAndNewlines)
        session = Self.load(for: base)
    }

    var userId: String? { session?.userId }

    /// One renewal at a time: refresh tokens can only be used once, so two at
    /// the same moment would make Supabase reject the second.
    private var renewal: Task<Session, Error>?

    /// A valid access token, refreshing or signing in when needed.
    /// Only signs up a new account when there is no session at all, so the
    /// device never silently loses its room memberships.
    func accessToken() async throws -> String {
        if let s = session, s.expiresAt.timeIntervalSinceNow > 120 { return s.accessToken }
        if let running = renewal { return try await running.value.accessToken }
        let current = session
        let task = Task { () throws -> Session in
            if let current {
                return try await self.authRequest("/auth/v1/token?grant_type=refresh_token",
                                                  body: ["refresh_token": current.refreshToken])
            }
            return try await self.authRequest("/auth/v1/signup", body: ["data": [String: String]()])
        }
        renewal = task
        defer { renewal = nil }
        return try await task.value.accessToken
    }

    /// Calls a database function and returns its JSON result.
    func rpc(_ name: String, _ params: [String: Any] = [:]) async throws -> Any {
        let token = try await accessToken()
        guard let url = URL(string: baseURL + "/rest/v1/rpc/" + name) else { throw Failure.server("Bad project URL") }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue(key, forHTTPHeaderField: "apikey")
        req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try JSONSerialization.data(withJSONObject: params)
        let (data, response) = try await URLSession.shared.data(for: req)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        let json = try? JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed])
        guard (200..<300).contains(status), let json else {
            throw Failure.server(Self.message(from: json, data: data, status: status))
        }
        return json
    }

    func rpcString(_ name: String, _ params: [String: Any] = [:]) async throws -> String {
        guard let s = try await rpc(name, params) as? String else { throw Failure.server("Unexpected answer from \(name)") }
        return s
    }

    // MARK: Private

    private func authRequest(_ path: String, body: [String: Any]) async throws -> Session {
        guard let url = URL(string: baseURL + path) else { throw Failure.server("Bad project URL") }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue(key, forHTTPHeaderField: "apikey")
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try JSONSerialization.data(withJSONObject: body)
        let (data, response) = try await URLSession.shared.data(for: req)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        guard status == 200, let json,
              let access = json["access_token"] as? String,
              let refresh = json["refresh_token"] as? String,
              let expires = json["expires_in"] as? Double,
              let user = (json["user"] as? [String: Any])?["id"] as? String else {
            throw Failure.server(Self.message(from: json, data: data, status: status))
        }
        let s = Session(accessToken: access, refreshToken: refresh,
                        expiresAt: Date().addingTimeInterval(expires), userId: user)
        session = s
        Self.save(s, for: baseURL)
        return s
    }

    private static func message(from json: Any?, data: Data, status: Int) -> String {
        if let j = json as? [String: Any] {
            if (j["error_code"] as? String) == "anonymous_provider_disabled" {
                return "Anonymous sign-ins are off. Turn them on in Supabase: Authentication → Sign In / Providers."
            }
            for k in ["msg", "message", "error_description", "error"] {
                if let m = j[k] as? String { return m }
            }
        }
        if status == 404 { return "The room functions are missing. Run supabase/setup.sql in the Supabase SQL Editor." }
        return String(data: data, encoding: .utf8).map { "Error \(status): \($0.prefix(200))" } ?? "Error \(status)"
    }

    private static var fileURL: URL { Storage.root.appendingPathComponent("auth.json") }

    private static func load(for base: String) -> Session? {
        guard let data = try? Data(contentsOf: fileURL),
              let all = try? JSONDecoder().decode([String: Session].self, from: data) else { return nil }
        return all[base]
    }

    private static func save(_ s: Session, for base: String) {
        var all = (try? Data(contentsOf: fileURL)).flatMap { try? JSONDecoder().decode([String: Session].self, from: $0) } ?? [:]
        all[base] = s
        guard let data = try? JSONEncoder().encode(all) else { return }
        try? data.write(to: fileURL, options: [.atomic])
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: fileURL.path)
    }
}
