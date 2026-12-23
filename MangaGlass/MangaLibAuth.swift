import SwiftUI
import WebKit
import CryptoKit
import Security
import Foundation

final class MangaLibSession: ObservableObject {
    static let shared = MangaLibSession()
    @Published var token: String
    @Published var refreshToken: String
    @Published var userName: String
    @Published var userId: String

    private init() {
        token = UserDefaults.standard.string(forKey: "mg_mgl_token") ?? ""
        refreshToken = UserDefaults.standard.string(forKey: "mg_mgl_refresh") ?? ""
        userName = UserDefaults.standard.string(forKey: "mg_mgl_user") ?? ""
        userId = UserDefaults.standard.string(forKey: "mg_mgl_uid") ?? ""
    }

    var isLoggedIn: Bool { !token.isEmpty }

    func save(token: String, refreshToken: String, userName: String) {
        self.token = token
        if !refreshToken.isEmpty { self.refreshToken = refreshToken }
        if !userName.isEmpty { self.userName = userName }
        UserDefaults.standard.set(self.token, forKey: "mg_mgl_token")
        UserDefaults.standard.set(self.refreshToken, forKey: "mg_mgl_refresh")
        UserDefaults.standard.set(self.userName, forKey: "mg_mgl_user")
    }

    func saveUserId(_ id: String) {
        guard !id.isEmpty else { return }
        userId = id
        UserDefaults.standard.set(id, forKey: "mg_mgl_uid")
    }

    func update(token: String, refreshToken: String) {
        guard !token.isEmpty else { return }
        self.token = token
        if !refreshToken.isEmpty { self.refreshToken = refreshToken }
        UserDefaults.standard.set(self.token, forKey: "mg_mgl_token")
        UserDefaults.standard.set(self.refreshToken, forKey: "mg_mgl_refresh")
    }

    func logout() {
        token = ""
        refreshToken = ""
        userName = ""
        userId = ""
        UserDefaults.standard.removeObject(forKey: "mg_mgl_token")
        UserDefaults.standard.removeObject(forKey: "mg_mgl_refresh")
        UserDefaults.standard.removeObject(forKey: "mg_mgl_user")
        UserDefaults.standard.removeObject(forKey: "mg_mgl_uid")
    }
}

struct MangaLibAuthError: LocalizedError {
    let message: String
    var errorDescription: String? { message }
}

// MARK: - JSON helpers

enum MGJSON {
    static func str(_ any: Any?) -> String? {
        guard let any else { return nil }
        if let s = any as? String { return s }
        if let n = any as? Int { return String(n) }
        if let n = any as? Double { return n == n.rounded() ? String(Int(n)) : String(n) }
        if let n = any as? NSNumber { return n.stringValue }
        if let b = any as? Bool { return b ? "true" : "false" }
        return nil
    }

    static func int(_ any: Any?) -> Int? {
        guard let any else { return nil }
        if let n = any as? Int { return n }
        if let n = any as? Double { return Int(n) }
        if let n = any as? NSNumber { return n.intValue }
        if let s = any as? String { return Int(s) }
        return nil
    }

    static func findString(in any: Any, keys: [String]) -> String? {
        if let dict = any as? [String: Any] {
            for key in keys {
                if let value = str(dict[key]), !value.isEmpty { return value }
            }
            for value in dict.values {
                if let found = findString(in: value, keys: keys) { return found }
            }
        } else if let arr = any as? [Any] {
            for value in arr {
                if let found = findString(in: value, keys: keys) { return found }
            }
        }
        return nil
    }
}

// MARK: - MangaLib OAuth (Authorization Code + PKCE, client_id=1)

struct MangaLibOAuthTarget: Identifiable {
    let id = UUID()
    let provider: String
    let url: String
    let verifier: String
}

enum MangaLibOAuth {
    static let authBase = "https://auth.lib.social"
    static let apiBase = "https://api.lib.social/api"
    static let redirectURI = "https://mangalib.me/ru/front/auth/oauth/callback"
    static let clientID = "1"
    static let userAgent = "Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Mobile/15E148 Safari/604.1"

    struct PKCE {
        let verifier: String
        let challenge: String
        let state: String
    }

    static func makePKCE() -> PKCE {
        let verifier = randomURLSafe(64)
        let digest = SHA256.hash(data: Data(verifier.utf8))
        let challenge = base64URL(Data(digest))
        let state = randomURLSafe(24)
        return PKCE(verifier: verifier, challenge: challenge, state: state)
    }

    private static func randomURLSafe(_ count: Int) -> String {
        var bytes = [UInt8](repeating: 0, count: count)
        _ = SecRandomCopyBytes(kSecRandomDefault, count, &bytes)
        return base64URL(Data(bytes))
    }

    private static func base64URL(_ data: Data) -> String {
        data.base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    static func authorizeURL(pkce: PKCE) -> URL {
        var comps = URLComponents(string: authBase + "/auth/oauth/authorize")!
        comps.queryItems = [
            URLQueryItem(name: "scope", value: ""),
            URLQueryItem(name: "client_id", value: clientID),
            URLQueryItem(name: "response_type", value: "code"),
            URLQueryItem(name: "redirect_uri", value: redirectURI),
            URLQueryItem(name: "state", value: pkce.state),
            URLQueryItem(name: "code_challenge", value: pkce.challenge),
            URLQueryItem(name: "code_challenge_method", value: "S256")
        ]
        return comps.url!
    }

    static func code(fromRedirect raw: String) -> String? {
        guard let comps = URLComponents(string: raw) else { return nil }
        let path = comps.path
        guard path.contains("callback") || path.contains("oauth") else { return nil }
        return comps.queryItems?.first(where: { $0.name == "code" })?.value
    }

    static func exchange(code: String, verifier: String) async throws -> (access: String, refresh: String) {
        let body: [String: Any] = [
            "grant_type": "authorization_code",
            "client_id": clientID,
            "redirect_uri": redirectURI,
            "code_verifier": verifier,
            "code": code
        ]
        return try await tokenRequest(body)
    }

    static func refresh(refreshToken: String) async throws -> (access: String, refresh: String) {
        let body: [String: Any] = [
            "grant_type": "refresh_token",
            "client_id": clientID,
            "refresh_token": refreshToken,
            "scope": ""
        ]
        return try await tokenRequest(body)
    }

    private static func tokenRequest(_ body: [String: Any]) async throws -> (access: String, refresh: String) {
        var req = URLRequest(url: URL(string: apiBase + "/auth/oauth/token")!)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        req.setValue("1", forHTTPHeaderField: "Site-Id")
        req.setValue("https://mangalib.me/", forHTTPHeaderField: "Referer")
        req.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        req.httpBody = try JSONSerialization.data(withJSONObject: body)
        req.timeoutInterval = 25
        let (data, resp) = try await URLSession.shared.data(for: req)
        let json = (try? JSONSerialization.jsonObject(with: data)) ?? [:]
        let status = (resp as? HTTPURLResponse)?.statusCode ?? 0
        let access = MGJSON.findString(in: json, keys: ["access_token", "accessToken", "token"]) ?? ""
        let refresh = MGJSON.findString(in: json, keys: ["refresh_token", "refreshToken"]) ?? ""
        if (200..<300).contains(status), !access.isEmpty {
            return (access, refresh)
        }
        let message = MGJSON.findString(in: json, keys: ["message", "error_description", "error"]) ?? "MangaLib не принял вход (код \(status)). Попробуй ещё раз."
        throw MangaLibAuthError(message: message)
    }

    static func name(fromToken token: String) -> String? {
        let parts = token.components(separatedBy: ".")
        guard parts.count >= 2 else { return nil }
        var b64 = parts[1].replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        while b64.count % 4 != 0 { b64 += "=" }
        guard let data = Data(base64Encoded: b64),
              let obj = try? JSONSerialization.jsonObject(with: data) else { return nil }
        return MGJSON.findString(in: obj, keys: ["username", "nickname", "name", "login"])
    }
}

// MARK: - Native MangaLib login (OAuth flow, Altcha proof-of-work)

enum MangaLibAuthService {
    private static let base = MangaLibOAuth.authBase
    private static let userAgent = MangaLibOAuth.userAgent

    final class RedirectCatcher: NSObject, URLSessionTaskDelegate {
        var location: String?
        var code: String?

        func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
            let url = request.url?.absoluteString ?? ""
            location = url
            if let found = MangaLibOAuth.code(fromRedirect: url) {
                code = found
                completionHandler(nil)
                return
            }
            completionHandler(request)
        }
    }

    static func login(login: String, password: String) async throws -> (token: String, refreshToken: String, userName: String) {
        let pkce = MangaLibOAuth.makePKCE()
        let catcher = RedirectCatcher()
        let config = URLSessionConfiguration.ephemeral
        config.httpShouldSetCookies = true
        config.httpCookieAcceptPolicy = .always
        let session = URLSession(configuration: config, delegate: catcher, delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }

        // 1. Start OAuth authorize: it redirects to the login page and remembers the app (client_id=1)
        let authURL = MangaLibOAuth.authorizeURL(pkce: pkce)
        var startReq = URLRequest(url: authURL)
        startReq.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        let (pageData, pageResponse) = try await session.data(for: startReq)
        if let code = catcher.code {
            return try await complete(code: code, verifier: pkce.verifier, login: login)
        }
        let html = String(data: pageData, encoding: .utf8) ?? ""
        guard let csrf = firstMatch(#"name="_token"\s+value="([^"]+)""#, in: html) else {
            let status = (pageResponse as? HTTPURLResponse)?.statusCode ?? 0
            throw MangaLibAuthError(message: "Страница входа MangaLib не открылась (код \(status)). Попробуй ещё раз.")
        }

        // 2. Altcha challenge
        let challengeURL = URL(string: base + "/altcha/challenge")!
        let (challengeData, _) = try await session.data(for: request(challengeURL, method: "GET", referer: authURL.absoluteString))
        guard let challenge = try? JSONSerialization.jsonObject(with: challengeData) as? [String: Any],
              let algorithm = challenge["algorithm"] as? String,
              let challengeHash = challenge["challenge"] as? String,
              let salt = challenge["salt"] as? String,
              let signature = challenge["signature"] as? String else {
            throw MangaLibAuthError(message: "Проверка защиты MangaLib не загрузилась. Попробуй ещё раз.")
        }
        let maxNumber = (challenge["maxnumber"] as? Int) ?? 100000
        let started = Date()
        let solution = try await Task.detached(priority: .userInitiated) {
            try solveChallenge(challenge: challengeHash, salt: salt, maxNumber: maxNumber)
        }.value
        let took = Int(Date().timeIntervalSince(started) * 1000)
        let payloadObject: [String: Any] = [
            "algorithm": algorithm,
            "challenge": challengeHash,
            "number": solution,
            "salt": salt,
            "signature": signature,
            "took": took
        ]
        let payloadData = try JSONSerialization.data(withJSONObject: payloadObject)
        let altcha = payloadData.base64EncodedString()

        // 3. Submit credentials, the server then continues the OAuth flow and redirects with a code
        let postURL = URL(string: base + "/auth/login")!
        let body = [
            "_token=" + encode(csrf),
            "login=" + encode(login),
            "password=" + encode(password),
            "remember=on",
            "altcha=" + encode(altcha)
        ].joined(separator: "&")
        var req = request(postURL, method: "POST", referer: authURL.absoluteString)
        req.setValue("application/x-www-form-urlencoded; charset=UTF-8", forHTTPHeaderField: "Content-Type")
        req.setValue("https://auth.lib.social", forHTTPHeaderField: "Origin")
        req.httpBody = body.data(using: .utf8)
        let (data, response) = try await session.data(for: req)
        if let code = catcher.code {
            return try await complete(code: code, verifier: pkce.verifier, login: login)
        }
        if let location = catcher.location, let code = MangaLibOAuth.code(fromRedirect: location) {
            return try await complete(code: code, verifier: pkce.verifier, login: login)
        }
        let text = String(data: data, encoding: .utf8) ?? ""
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        if let htmlError = firstMatch(#"form-input__error">([^<]+)<"#, in: text) ?? firstMatch(#"text-danger[^>]*>\s*([^<]+)<"#, in: text) {
            throw MangaLibAuthError(message: decodeEntities(htmlError).trimmingCharacters(in: .whitespacesAndNewlines))
        }
        if status >= 400 {
            throw MangaLibAuthError(message: "MangaLib отклонил вход (код \(status)). Попробуй ещё раз.")
        }
        throw MangaLibAuthError(message: "Не получилось войти. Проверь логин и пароль и попробуй ещё раз.")
    }

    private static func complete(code: String, verifier: String, login: String) async throws -> (token: String, refreshToken: String, userName: String) {
        let tokens = try await MangaLibOAuth.exchange(code: code, verifier: verifier)
        let name = MangaLibOAuth.name(fromToken: tokens.access) ?? nameFromLogin(login)
        return (tokens.access, tokens.refresh, name)
    }

    private static func request(_ url: URL, method: String, referer: String? = nil) -> URLRequest {
        var req = URLRequest(url: url)
        req.httpMethod = method
        req.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        req.setValue("ru-RU,ru;q=0.9", forHTTPHeaderField: "Accept-Language")
        req.setValue("text/html,application/xhtml+xml,application/xml;q=0.9,*/*;q=0.8", forHTTPHeaderField: "Accept")
        if let referer { req.setValue(referer, forHTTPHeaderField: "Referer") }
        req.timeoutInterval = 25
        return req
    }

    private static func solveChallenge(challenge: String, salt: String, maxNumber: Int) throws -> Int {
        for n in 0...maxNumber {
            let hash = SHA256.hash(data: Data((salt + String(n)).utf8))
            var hex = ""
            hex.reserveCapacity(64)
            for byte in hash { hex += String(format: "%02x", byte) }
            if hex == challenge { return n }
        }
        throw MangaLibAuthError(message: "Проверка защиты не прошла. Попробуй ещё раз.")
    }

    private static func encode(_ value: String) -> String {
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        return value.addingPercentEncoding(withAllowedCharacters: allowed) ?? value
    }

    private static func firstMatch(_ pattern: String, in text: String) -> String? {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { return nil }
        let ns = text as NSString
        guard let match = regex.firstMatch(in: text, range: NSRange(location: 0, length: ns.length)), match.numberOfRanges > 1 else { return nil }
        return ns.substring(with: match.range(at: 1))
    }

    private static func nameFromLogin(_ login: String) -> String {
        let name = login.components(separatedBy: "@").first ?? login
        return name.isEmpty ? "MangaLib" : name
    }

    private static func decodeEntities(_ text: String) -> String {
        var result = text
        result = result.replacingOccurrences(of: "&quot;", with: "\"")
        result = result.replacingOccurrences(of: "&#039;", with: "'")
        result = result.replacingOccurrences(of: "&amp;", with: "&")
        result = result.replacingOccurrences(of: "&lt;", with: "<")
        result = result.replacingOccurrences(of: "&gt;", with: ">")
        return result
    }
}

// MARK: - Native Account UI

struct AccountView: View {
    var embedded: Bool = false
    @ObservedObject var session = MangaLibSession.shared
    @Environment(\.dismiss) private var dismiss
    @State private var tab: AuthTab = .login
    @State private var login = ""
    @State private var password = ""
    @State private var busy = false
    @State private var errorText = ""
    @State private var oauthTarget: MangaLibOAuthTarget?

    private let tint = Color(red: 0.37, green: 0.36, blue: 0.9)

    enum AuthTab { case login, register }

    var body: some View {
        ZStack {
            AnimatedBackground(mode: .manga)
            ScrollView {
                VStack(spacing: 20) {
                    header
                    if session.isLoggedIn { MangaLibProfileView() } else { guestContent }
                }
                .padding(.horizontal, 20)
                .padding(.bottom, embedded ? 24 : 40)
            }
            .scrollIndicators(.hidden)
        }
        .navigationDestination(for: MediaItem.self) { item in
            DetailView(item: item, mode: .manga)
        }
        .fullScreenCover(item: $oauthTarget) { target in
            MangaLibWebScreen(target: target)
        }
    }

    private var header: some View {
        HStack {
            Text("Аккаунт")
                .font(.system(size: 30, weight: .bold, design: .rounded))
                .foregroundStyle(.white)
            Spacer()
            if !embedded {
                Button { dismiss() } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 15, weight: .bold))
                        .foregroundStyle(.white)
                        .frame(width: 42, height: 42)
                        .modifier(GlassSurface(shape: Circle(), tint: .white, opacity: 0.1))
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.top, 12)
    }

    private var guestContent: some View {
        VStack(spacing: 16) {
            VStack(alignment: .leading, spacing: 8) {
                Image(systemName: "books.vertical.fill")
                    .font(.system(size: 30, weight: .semibold))
                    .foregroundStyle(.white)
                Text("MangaLib")
                    .font(.system(size: 24, weight: .bold, design: .rounded))
                    .foregroundStyle(.white)
                Text("Войди в аккаунт, чтобы открыть полный профиль MangaLib: закладки, списки чтения, уведомления и главы, доступные только с аккаунтом.")
                    .font(.system(size: 14))
                    .foregroundStyle(.white.opacity(0.7))
                    .lineSpacing(3)
            }
            .padding(20)
            .frame(maxWidth: .infinity, alignment: .leading)
            .modifier(GlassSurface(shape: RoundedRectangle(cornerRadius: 28, style: .continuous), tint: tint, opacity: 0.16))

            HStack(spacing: 6) {
                tabButton("Вход", .login)
                tabButton("Регистрация", .register)
            }
            .padding(4)
            .modifier(GlassSurface(shape: Capsule(), tint: .white, opacity: 0.08))

            if tab == .login { loginForm } else { registerForm }
        }
    }

    private func tabButton(_ title: String, _ value: AuthTab) -> some View {
        Button {
            withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) {
                tab = value
                errorText = ""
            }
        } label: {
            Text(title)
                .font(.system(size: 14, weight: .bold, design: .rounded))
                .foregroundStyle(tab == value ? .white : .white.opacity(0.6))
                .frame(maxWidth: .infinity)
                .frame(height: 38)
                .modifier(GlassSurface(shape: Capsule(), tint: tint, opacity: tab == value ? 0.4 : 0.0))
        }
        .buttonStyle(.plain)
    }

    private var loginForm: some View {
        VStack(spacing: 12) {
            GlassInputField(icon: "envelope.fill", placeholder: "Email или никнейм", text: $login, secure: false)
            GlassInputField(icon: "lock.fill", placeholder: "Пароль", text: $password, secure: true)
            if !errorText.isEmpty {
                Text(errorText)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Color(red: 1.0, green: 0.45, blue: 0.45))
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 4)
            }
            Button {
                submitLogin()
            } label: {
                HStack(spacing: 8) {
                    if busy {
                        ProgressView().tint(.white)
                    } else {
                        Image(systemName: "arrow.right.circle.fill")
                    }
                    Text(busy ? "Входим..." : "Войти")
                        .font(.system(size: 16, weight: .bold, design: .rounded))
                }
                .foregroundStyle(.white)
                .frame(maxWidth: .infinity).frame(height: 54)
                .modifier(GlassSurface(shape: Capsule(), tint: tint, opacity: 0.42))
            }
            .buttonStyle(.plain)
            .disabled(busy || login.trimmingCharacters(in: .whitespaces).isEmpty || password.isEmpty)
            .opacity((busy || login.trimmingCharacters(in: .whitespaces).isEmpty || password.isEmpty) ? 0.55 : 1)

            Text("Проверка защиты от ботов проходит прямо в приложении.")
                .font(.system(size: 12))
                .foregroundStyle(.white.opacity(0.45))
                .multilineTextAlignment(.center)
                .padding(.top, 2)

            HStack(spacing: 10) {
                Rectangle().fill(.white.opacity(0.12)).frame(height: 1)
                Text("или через соцсеть")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.white.opacity(0.45))
                    .fixedSize()
                Rectangle().fill(.white.opacity(0.12)).frame(height: 1)
            }
            .padding(.vertical, 4)

            socialButton("Войти через ВК", icon: "person.2.fill", color: Color(red: 0.28, green: 0.52, blue: 0.9), provider: "vkontakte")
            socialButton("Войти через Яндекс", icon: "y.circle.fill", color: Color(red: 0.95, green: 0.25, blue: 0.2), provider: "yandex")
            socialButton("Войти через Google", icon: "g.circle.fill", color: Color(red: 0.26, green: 0.52, blue: 0.96), provider: "google")
        }
    }

    private var registerForm: some View {
        VStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 8) {
                Text("Создать аккаунт")
                    .font(.system(size: 18, weight: .bold, design: .rounded))
                    .foregroundStyle(.white)
                Text("MangaLib создаёт новые аккаунты через ВК, Яндекс или Facebook. Выбери сервис: откроется только его страница входа, после неё аккаунт сам подключится к приложению.")
                    .font(.system(size: 13))
                    .foregroundStyle(.white.opacity(0.68))
                    .lineSpacing(3)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(16)
            .modifier(GlassSurface(shape: RoundedRectangle(cornerRadius: 22, style: .continuous), tint: .white, opacity: 0.07))

            socialButton("Продолжить с ВК", icon: "person.2.fill", color: Color(red: 0.28, green: 0.52, blue: 0.9), provider: "vkontakte")
            socialButton("Продолжить с Яндекс", icon: "y.circle.fill", color: Color(red: 0.95, green: 0.25, blue: 0.2), provider: "yandex")
            socialButton("Продолжить с Facebook", icon: "f.circle.fill", color: Color(red: 0.15, green: 0.42, blue: 0.9), provider: "facebook")
        }
    }

    private func socialButton(_ title: String, icon: String, color: Color, provider: String) -> some View {
        Button {
            let pkce = MangaLibOAuth.makePKCE()
            let url = MangaLibOAuth.authorizeURL(pkce: pkce).absoluteString
            oauthTarget = MangaLibOAuthTarget(provider: provider, url: url, verifier: pkce.verifier)
        } label: {
            HStack(spacing: 10) {
                Image(systemName: icon)
                    .font(.system(size: 20, weight: .semibold))
                    .foregroundStyle(color)
                Text(title)
                    .font(.system(size: 15, weight: .bold, design: .rounded))
                    .foregroundStyle(.white)
                Spacer()
                Image(systemName: "chevron.right")
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(.white.opacity(0.4))
            }
            .padding(.horizontal, 18)
            .frame(maxWidth: .infinity).frame(height: 56)
            .modifier(GlassSurface(shape: Capsule(), tint: color, opacity: 0.18))
        }
        .buttonStyle(.plain)
    }

    private func submitLogin() {
        guard !busy else { return }
        errorText = ""
        busy = true
        let loginValue = login.trimmingCharacters(in: .whitespacesAndNewlines)
        let passwordValue = password
        Task {
            do {
                let result = try await MangaLibAuthService.login(login: loginValue, password: passwordValue)
                await MainActor.run {
                    session.save(token: result.token, refreshToken: result.refreshToken, userName: result.userName)
                    busy = false
                    password = ""
                    errorText = ""
                }
            } catch let error as URLError {
                await MainActor.run {
                    busy = false
                    errorText = "Нет связи с MangaLib. Проверь интернет и попробуй ещё раз. (код \(error.errorCode))"
                }
            } catch {
                await MainActor.run {
                    busy = false
                    errorText = error.localizedDescription
                }
            }
        }
    }
}

struct GlassInputField: View {
    let icon: String
    let placeholder: String
    @Binding var text: String
    let secure: Bool

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: icon)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(.white.opacity(0.6))
                .frame(width: 22)
            Group {
                if secure {
                    SecureField("", text: $text, prompt: Text(placeholder).foregroundStyle(.white.opacity(0.45)))
                } else {
                    TextField("", text: $text, prompt: Text(placeholder).foregroundStyle(.white.opacity(0.45)))
                }
            }
            .font(.system(size: 16, weight: .medium))
            .foregroundStyle(.white)
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
            .textContentType(secure ? .password : .username)
        }
        .padding(.horizontal, 16)
        .frame(height: 56)
        .modifier(GlassSurface(shape: RoundedRectangle(cornerRadius: 20, style: .continuous), tint: .white, opacity: 0.09))
    }
}

// MARK: - OAuth screen (MangaLib authorize page in a web view)

struct MangaLibWebScreen: View {
    let target: MangaLibOAuthTarget
    @Environment(\.dismiss) private var dismiss
    @State private var busy = false
    @State private var errorText = ""

    var body: some View {
        ZStack {
            AnimatedBackground(mode: .manga)
            VStack(spacing: 0) {
                HStack {
                    Text("Вход через \(providerTitle)")
                        .font(.system(size: 18, weight: .bold, design: .rounded))
                        .foregroundStyle(.white)
                    Spacer()
                    Button { dismiss() } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 14, weight: .bold))
                            .foregroundStyle(.white)
                            .frame(width: 40, height: 40)
                            .modifier(GlassSurface(shape: Circle(), tint: .white, opacity: 0.1))
                    }
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, 18)
                .padding(.top, 10)
                .padding(.bottom, 10)

                ZStack {
                    MangaLibWebView(startURL: target.url, provider: target.provider) { code in
                        exchange(code)
                    }
                    .clipShape(RoundedRectangle(cornerRadius: 26, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 26, style: .continuous).strokeBorder(Color.white.opacity(0.12), lineWidth: 1))
                    .padding(.horizontal, 10)
                    .padding(.bottom, 10)

                    if busy {
                        VStack(spacing: 10) {
                            ProgressView().tint(.white)
                            Text("Подключаем аккаунт...")
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(.white)
                        }
                        .padding(20)
                        .modifier(GlassSurface(shape: RoundedRectangle(cornerRadius: 22, style: .continuous), tint: .black, opacity: 0.55))
                    }
                }
            }
        }
        .preferredColorScheme(.dark)
        .overlay(alignment: .bottom) {
            if !errorText.isEmpty {
                Text(errorText)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Color(red: 1.0, green: 0.45, blue: 0.45))
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 18)
                    .padding(.bottom, 24)
            }
        }
    }

    private var providerTitle: String {
        switch target.provider {
        case "vkontakte": return "ВК"
        case "yandex": return "Яндекс"
        case "google": return "Google"
        case "facebook": return "Facebook"
        default: return "соцсеть"
        }
    }

    private func exchange(_ code: String) {
        guard !busy else { return }
        busy = true
        errorText = ""
        let verifier = target.verifier
        Task {
            do {
                let tokens = try await MangaLibOAuth.exchange(code: code, verifier: verifier)
                await MainActor.run {
                    MangaLibSession.shared.save(token: tokens.access, refreshToken: tokens.refresh, userName: MangaLibOAuth.name(fromToken: tokens.access) ?? "MangaLib")
                    busy = false
                    dismiss()
                }
            } catch {
                await MainActor.run {
                    busy = false
                    errorText = error.localizedDescription
                }
            }
        }
    }
}

struct MangaLibWebView: UIViewRepresentable {
    let startURL: String
    let provider: String
    let onCode: (String) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(provider: provider, onCode: onCode) }

    func makeUIView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .default()
        config.defaultWebpagePreferences.allowsContentJavaScript = true
        let webView = WKWebView(frame: .zero, configuration: config)
        webView.navigationDelegate = context.coordinator
        webView.customUserAgent = MangaLibOAuth.userAgent
        webView.isOpaque = false
        webView.backgroundColor = .clear
        if let url = URL(string: startURL) {
            webView.load(URLRequest(url: url))
        }
        return webView
    }

    func updateUIView(_ webView: WKWebView, context: Context) {}

    final class Coordinator: NSObject, WKNavigationDelegate {
        let provider: String
        let onCode: (String) -> Void
        private var finished = false
        private var clickedProvider = false

        init(provider: String, onCode: @escaping (String) -> Void) {
            self.provider = provider
            self.onCode = onCode
        }

        func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction, decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
            if let url = navigationAction.request.url {
                let absolute = url.absoluteString
                let isCallback = absolute.hasPrefix(MangaLibOAuth.redirectURI) || (url.host == "mangalib.me" && url.path.contains("oauth/callback"))
                if isCallback, let code = MangaLibOAuth.code(fromRedirect: absolute) {
                    finish(code)
                    decisionHandler(.cancel)
                    return
                }
            }
            decisionHandler(.allow)
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            guard !finished else { return }
            if let url = webView.url?.absoluteString, let code = MangaLibOAuth.code(fromRedirect: url), url.contains("mangalib.me") {
                finish(code)
                return
            }
            guard !clickedProvider, let url = webView.url?.absoluteString, url.hasPrefix(MangaLibOAuth.authBase) else { return }
            let p = provider
            guard p.range(of: "^[a-z]+$", options: .regularExpression) != nil else { return }
            clickedProvider = true
            let js = """
            (function(){
              var p = '\(p)';
              var links = document.querySelectorAll('a[href*="/auth/oauth/redirect/"]');
              for (var i = 0; i < links.length; i++) {
                var h = links[i].getAttribute('href') || '';
                if (h.indexOf('/' + p) > -1) { links[i].click(); return true; }
              }
              return false;
            })()
            """
            webView.evaluateJavaScript(js) { [weak self] result, _ in
                if let ok = result as? Bool, !ok {
                    self?.clickedProvider = false
                }
            }
        }

        private func finish(_ code: String) {
            guard !finished else { return }
            finished = true
            DispatchQueue.main.async { self.onCode(code) }
        }
    }
}
