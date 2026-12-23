import SwiftUI
import WebKit
import CryptoKit
import Foundation

final class MangaLibSession: ObservableObject {
    static let shared = MangaLibSession()
    @Published var token: String
    @Published var userName: String

    private init() {
        token = UserDefaults.standard.string(forKey: "mg_mgl_token") ?? ""
        userName = UserDefaults.standard.string(forKey: "mg_mgl_user") ?? ""
    }

    var isLoggedIn: Bool { !token.isEmpty }

    func save(token: String, userName: String) {
        self.token = token
        self.userName = userName
        UserDefaults.standard.set(token, forKey: "mg_mgl_token")
        UserDefaults.standard.set(userName, forKey: "mg_mgl_user")
    }

    func logout() {
        token = ""
        userName = ""
        UserDefaults.standard.removeObject(forKey: "mg_mgl_token")
        UserDefaults.standard.removeObject(forKey: "mg_mgl_user")
    }
}

// MARK: - Native MangaLib login (MangaLib auth API, Altcha proof-of-work)

struct MangaLibAuthError: LocalizedError {
    let message: String
    var errorDescription: String? { message }
}

enum MangaLibAuthService {
    private static let base = "https://auth.lib.social"
    private static let userAgent = "Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Mobile/15E148 Safari/604.1"

    final class RedirectCatcher: NSObject, URLSessionTaskDelegate {
        var location: String?
        func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
            location = request.url?.absoluteString
            completionHandler(nil)
        }
    }

    static func login(login: String, password: String) async throws -> (token: String, userName: String) {
        let config = URLSessionConfiguration.ephemeral
        config.httpShouldSetCookies = true
        config.httpCookieAcceptPolicy = .always
        let catcher = RedirectCatcher()
        let session = URLSession(configuration: config, delegate: catcher, delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }

        // 1. Login page with CSRF token
        let pageURL = URL(string: base + "/auth/login")!
        let (pageData, pageResponse) = try await session.data(for: request(pageURL, method: "GET"))
        let html = String(data: pageData, encoding: .utf8) ?? ""
        guard let csrf = firstMatch(#"name="_token"\s+value="([^"]+)""#, in: html) else {
            let status = (pageResponse as? HTTPURLResponse)?.statusCode ?? 0
            throw MangaLibAuthError(message: "Страница входа MangaLib не открылась (код \(status)). Попробуй ещё раз.")
        }

        // 2. Altcha challenge
        let challengeURL = URL(string: base + "/altcha/challenge")!
        let (challengeData, _) = try await session.data(for: request(challengeURL, method: "GET", referer: pageURL.absoluteString))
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

        // 3. Submit credentials
        let postURL = URL(string: base + "/auth/login")!
        let body = [
            "_token=" + encode(csrf),
            "login=" + encode(login),
            "password=" + encode(password),
            "remember=on",
            "altcha=" + encode(altcha)
        ].joined(separator: "&")
        do {
            var req = request(postURL, method: "POST", referer: pageURL.absoluteString)
            req.setValue("application/x-www-form-urlencoded; charset=UTF-8", forHTTPHeaderField: "Content-Type")
            req.setValue("https://auth.lib.social", forHTTPHeaderField: "Origin")
            req.httpBody = body.data(using: .utf8)
            let (data, response) = try await session.data(for: req)
            let http = response as? HTTPURLResponse
            let location = catcher.location ?? http?.value(forHTTPHeaderField: "Location")
            let text = String(data: data, encoding: .utf8) ?? ""
            if let location, let token = extractToken(from: location) ?? extractToken(from: text) {
                let name = userNameFromToken(token) ?? nameFromLogin(login)
                return (token, name)
            }
            if let token = extractToken(from: text) {
                return (token, userNameFromToken(token) ?? nameFromLogin(login))
            }
            if let htmlError = firstMatch(#"form-input__error">([^<]+)<"#, in: text) ?? firstMatch(#"text-danger[^>]*>\s*([^<]+)<"#, in: text) {
                throw MangaLibAuthError(message: decodeEntities(htmlError).trimmingCharacters(in: .whitespacesAndNewlines))
            }
            if (http?.statusCode ?? 0) >= 400 {
                throw MangaLibAuthError(message: "MangaLib отклонил вход (код \(http?.statusCode ?? 0)). Попробуй ещё раз.")
            }
            throw MangaLibAuthError(message: "Не получилось войти. Проверь логин и пароль и попробуй ещё раз.")
        }
    }

    private static func request(_ url: URL, method: String, referer: String? = nil) -> URLRequest {
        var req = URLRequest(url: url)
        req.httpMethod = method
        req.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        req.setValue("text/html,application/xhtml+xml,application/json;q=0.9,*/*;q=0.8", forHTTPHeaderField: "Accept")
        req.setValue("ru-RU,ru;q=0.9", forHTTPHeaderField: "Accept-Language")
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

    private static func extractToken(from raw: String) -> String? {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.isEmpty { return nil }
        // JSON body with access_token
        if let data = text.data(using: .utf8),
           let obj = try? JSONSerialization.jsonObject(with: data) {
            if let token = findString(in: obj, keys: ["access_token", "accessToken", "token"]), !token.isEmpty { return token }
        }
        // Token in URL query or fragment
        if let comps = URLComponents(string: text) {
            if let token = comps.queryItems?.first(where: { ["token", "access_token", "auth"].contains($0.name) })?.value, !token.isEmpty {
                return normalizeToken(token) ?? token
            }
            if let fragment = comps.fragment {
                if let token = URLComponents(string: "https://x/?" + fragment)?.queryItems?.first?.value, !token.isEmpty {
                    return normalizeToken(token) ?? token
                }
                if fragment.contains("token") {
                    if let range = fragment.range(of: "token=") {
                        let rest = String(fragment[range.upperBound...]).components(separatedBy: "&").first ?? ""
                        if !rest.isEmpty { return normalizeToken(rest) ?? rest }
                    }
                }
                if fragment.hasPrefix("eyJ") { return fragment }
            }
        }
        // Raw auth JSON (localStorage)
        if let token = normalizeToken(text) { return token }
        // JWT inside text
        if let jwt = firstMatch(#"(eyJ[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+)"#, in: text) {
            return jwt
        }
        return nil
    }

    private static func normalizeToken(_ raw: String) -> String? {
        let decoded = raw.removingPercentEncoding ?? raw
        if let data = decoded.data(using: .utf8),
           let obj = try? JSONSerialization.jsonObject(with: data) {
            if let token = findString(in: obj, keys: ["access_token", "accessToken", "token"]), !token.isEmpty { return token }
        }
        if decoded.hasPrefix("eyJ") && decoded.components(separatedBy: ".").count == 3 { return decoded }
        return nil
    }

    private static func findString(in any: Any, keys: [String]) -> String? {
        if let dict = any as? [String: Any] {
            for key in keys {
                if let value = dict[key] as? String, !value.isEmpty { return value }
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

    private static func userNameFromToken(_ token: String) -> String? {
        let parts = token.components(separatedBy: ".")
        guard parts.count >= 2 else { return nil }
        var b64 = parts[1].replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        while b64.count % 4 != 0 { b64 += "=" }
        guard let data = Data(base64Encoded: b64),
              let obj = try? JSONSerialization.jsonObject(with: data) else { return nil }
        if let dict = obj as? [String: Any] {
            for key in ["username", "nickname", "login", "name"] {
                if let value = dict[key] as? String, !value.isEmpty { return value }
            }
        }
        return findString(in: obj, keys: ["username", "nickname", "login"])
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
    @State private var oauthURL: OAuthTarget?

    private let tint = Color(red: 0.37, green: 0.36, blue: 0.9)

    enum AuthTab { case login, register }
    struct OAuthTarget: Identifiable {
        let id = UUID()
        let url: String
    }

    var body: some View {
        ZStack {
            AnimatedBackground(mode: .manga)
            ScrollView {
                VStack(spacing: 20) {
                    header
                    if session.isLoggedIn { loggedInCard } else { guestContent }
                }
                .padding(.horizontal, 20)
                .padding(.bottom, embedded ? 24 : 40)
            }
            .scrollIndicators(.hidden)
        }
        .fullScreenCover(item: $oauthURL) { target in
            MangaLibWebScreen(startURL: target.url)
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

    private var loggedInCard: some View {
        VStack(spacing: 16) {
            VStack(spacing: 14) {
                ZStack {
                    Circle().fill(tint.opacity(0.35)).frame(width: 86, height: 86)
                    Text(String(session.userName.prefix(1)).uppercased())
                        .font(.system(size: 36, weight: .bold, design: .rounded))
                        .foregroundStyle(.white)
                }
                Text(session.userName.isEmpty ? "MangaLib" : session.userName)
                    .font(.system(size: 22, weight: .bold, design: .rounded))
                    .foregroundStyle(.white)
                Text("Аккаунт MangaLib подключён")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(.white.opacity(0.6))
            }
            .padding(24)
            .frame(maxWidth: .infinity)
            .modifier(GlassSurface(shape: RoundedRectangle(cornerRadius: 28, style: .continuous), tint: tint, opacity: 0.18))

            logoutButton
        }
    }

    private var logoutButton: some View {
        Button {
            session.logout()
            errorText = ""
        } label: {
            Text("Выйти")
                .font(.system(size: 15, weight: .bold, design: .rounded))
                .foregroundStyle(.white)
                .frame(maxWidth: .infinity).frame(height: 50)
                .modifier(GlassSurface(shape: Capsule(), tint: .red, opacity: 0.25))
        }
        .buttonStyle(.plain)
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
                Text("Войди в аккаунт, чтобы читать главы, доступные только с аккаунтом, и хранить закладки.")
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
                .modifier(GlassSurface(shape: Capsule(), tint: value == .login ? tint : tint, opacity: tab == value ? 0.4 : 0.0))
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

            socialButton("Войти через ВК", icon: "person.2.fill", color: Color(red: 0.28, green: 0.52, blue: 0.9), url: "https://auth.lib.social/auth/oauth/redirect/vkontakte?intent=login")
            socialButton("Войти через Яндекс", icon: "y.circle.fill", color: Color(red: 0.95, green: 0.25, blue: 0.2), url: "https://auth.lib.social/auth/oauth/redirect/yandex?intent=login")
            socialButton("Войти через Google", icon: "g.circle.fill", color: Color(red: 0.26, green: 0.52, blue: 0.96), url: "https://auth.lib.social/auth/oauth/redirect/google?intent=login")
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

            socialButton("Продолжить с ВК", icon: "person.2.fill", color: Color(red: 0.28, green: 0.52, blue: 0.9), url: "https://auth.lib.social/auth/oauth/redirect/vkontakte?intent=registration")
            socialButton("Продолжить с Яндекс", icon: "y.circle.fill", color: Color(red: 0.95, green: 0.25, blue: 0.2), url: "https://auth.lib.social/auth/oauth/redirect/yandex?intent=registration")
            socialButton("Продолжить с Facebook", icon: "f.circle.fill", color: Color(red: 0.15, green: 0.42, blue: 0.9), url: "https://auth.lib.social/auth/oauth/redirect/facebook?intent=registration")
        }
    }

    private func socialButton(_ title: String, icon: String, color: Color, url: String) -> some View {
        Button {
            oauthURL = OAuthTarget(url: url)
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
                    session.save(token: result.token, userName: result.userName)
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

// MARK: - OAuth sign-up screen (only the provider page, native shell)

struct MangaLibWebScreen: View {
    let startURL: String
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ZStack {
            AnimatedBackground(mode: .manga)
            VStack(spacing: 0) {
                HStack {
                    Text("MangaLib")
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

                MangaLibWebView(startURL: startURL) { token, name in
                    MangaLibSession.shared.save(token: token, userName: name)
                    dismiss()
                } onMessage: { _ in }
                .clipShape(RoundedRectangle(cornerRadius: 26, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 26, style: .continuous).strokeBorder(Color.white.opacity(0.12), lineWidth: 1))
                .padding(.horizontal, 10)
                .padding(.bottom, 10)
            }
        }
        .preferredColorScheme(.dark)
    }
}

struct MangaLibWebView: UIViewRepresentable {
    let startURL: String
    let onToken: (String, String) -> Void
    let onMessage: (String) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(onToken: onToken, onMessage: onMessage) }

    func makeUIView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .default()
        config.defaultWebpagePreferences.allowsContentJavaScript = true
        let controller = WKUserContentController()
        controller.add(context.coordinator, name: "mglAuth")
        let poll = """
        setInterval(function(){
          try {
            var raw = localStorage.getItem('auth') || localStorage.getItem('auth_token');
            if (raw && raw.length > 10 && raw !== window.__mglSent) {
              window.__mglSent = raw;
              window.webkit.messageHandlers.mglAuth.postMessage(raw);
            }
          } catch (e) {}
        }, 1000);
        """
        controller.addUserScript(WKUserScript(source: poll, injectionTime: .atDocumentEnd, forMainFrameOnly: true))
        config.userContentController = controller
        let webView = WKWebView(frame: .zero, configuration: config)
        webView.navigationDelegate = context.coordinator
        webView.customUserAgent = "Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Mobile/15E148 Safari/604.1"
        webView.isOpaque = false
        webView.backgroundColor = .clear
        if let url = URL(string: startURL) {
            webView.load(URLRequest(url: url))
        }
        return webView
    }

    func updateUIView(_ webView: WKWebView, context: Context) {}

    final class Coordinator: NSObject, WKNavigationDelegate, WKScriptMessageHandler {
        let onToken: (String, String) -> Void
        let onMessage: (String) -> Void
        private var finished = false

        init(onToken: @escaping (String, String) -> Void, onMessage: @escaping (String) -> Void) {
            self.onToken = onToken
            self.onMessage = onMessage
        }

        func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
            guard message.name == "mglAuth", let raw = message.body as? String else { return }
            if let parsed = AuthParse.parse(raw) {
                finish(token: parsed.0, name: parsed.1)
            }
        }

        func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction, decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
            if let url = navigationAction.request.url?.absoluteString, let parsed = AuthParse.parseURL(url) {
                finish(token: parsed.0, name: parsed.1)
                decisionHandler(.cancel)
                return
            }
            decisionHandler(.allow)
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            guard !finished else { return }
            webView.evaluateJavaScript("localStorage.getItem('auth') || localStorage.getItem('auth_token') || ''") { [weak self] result, _ in
                guard let self, let raw = result as? String, !raw.isEmpty, let parsed = AuthParse.parse(raw) else { return }
                self.finish(token: parsed.0, name: parsed.1)
            }
        }

        private func finish(token: String, name: String) {
            guard !finished else { return }
            finished = true
            DispatchQueue.main.async { self.onToken(token, name) }
        }
    }
}

enum AuthParse {
    static func parse(_ raw: String) -> (String, String)? {
        let decoded = raw.removingPercentEncoding ?? raw
        if let data = decoded.data(using: .utf8),
           let obj = try? JSONSerialization.jsonObject(with: data) {
            guard let token = findString(in: obj, keys: ["access_token", "accessToken", "token"]), !token.isEmpty else { return nil }
            let name = findString(in: obj, keys: ["username", "nickname", "login", "name"]) ?? "MangaLib"
            return (token, name)
        }
        if decoded.hasPrefix("eyJ") { return (decoded, "MangaLib") }
        return nil
    }

    static func parseURL(_ url: String) -> (String, String)? {
        if let comps = URLComponents(string: url) {
            if let token = comps.queryItems?.first(where: { ["token", "access_token", "auth"].contains($0.name) })?.value {
                if let parsed = parse(token) { return parsed }
                if !token.isEmpty { return (token, "MangaLib") }
            }
            if let fragment = comps.fragment, let parsed = parse(fragment) { return parsed }
        }
        if let range = url.range(of: "eyJ") {
            let rest = String(url[range.lowerBound...]).components(separatedBy: CharacterSet(charactersIn: "&#?")).first ?? ""
            if rest.components(separatedBy: ".").count == 3 { return (rest, "MangaLib") }
        }
        return nil
    }

    static func findString(in any: Any, keys: [String]) -> String? {
        if let dict = any as? [String: Any] {
            for key in keys {
                if let value = dict[key] as? String, !value.isEmpty { return value }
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
