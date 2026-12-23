import SwiftUI
import WebKit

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

struct AccountView: View {
    @ObservedObject var session = MangaLibSession.shared
    @Environment(\.dismiss) private var dismiss
    @State private var showLogin = false
    @State private var showRegister = false

    private let tint = Color(red: 0.37, green: 0.36, blue: 0.9)

    var body: some View {
        ZStack {
            AnimatedBackground(mode: .manga)
            ScrollView {
                VStack(spacing: 20) {
                    HStack {
                        Text("Аккаунт")
                            .font(.system(size: 30, weight: .bold, design: .rounded))
                            .foregroundStyle(.white)
                        Spacer()
                        Button { dismiss() } label: {
                            Image(systemName: "xmark")
                                .font(.system(size: 15, weight: .bold))
                                .foregroundStyle(.white)
                                .frame(width: 42, height: 42)
                                .modifier(GlassSurface(shape: Circle(), tint: .white, opacity: 0.1))
                        }
                        .buttonStyle(.plain)
                    }
                    .padding(.top, 12)

                    if session.isLoggedIn {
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

                        Button {
                            session.logout()
                        } label: {
                            Text("Выйти")
                                .font(.system(size: 15, weight: .bold, design: .rounded))
                                .foregroundStyle(.white)
                                .frame(maxWidth: .infinity).frame(height: 50)
                                .modifier(GlassSurface(shape: Capsule(), tint: .red, opacity: 0.25))
                        }
                        .buttonStyle(.plain)
                    } else {
                        VStack(alignment: .leading, spacing: 10) {
                            Image(systemName: "person.crop.circle.badge.checkmark")
                                .font(.system(size: 36, weight: .semibold))
                                .foregroundStyle(.white)
                            Text("Вход через MangaLib")
                                .font(.system(size: 21, weight: .bold, design: .rounded))
                                .foregroundStyle(.white)
                            Text("Войди или создай аккаунт на странице MangaLib. После входа приложение сохранит твой токен и аккаунт останется подключённым.")
                                .font(.system(size: 14))
                                .foregroundStyle(.white.opacity(0.7))
                                .lineSpacing(3)
                        }
                        .padding(20)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .modifier(GlassSurface(shape: RoundedRectangle(cornerRadius: 28, style: .continuous), tint: tint, opacity: 0.16))

                        Button {
                            showLogin = true
                        } label: {
                            HStack(spacing: 8) {
                                Image(systemName: "arrow.right.circle.fill")
                                Text("Войти")
                                    .font(.system(size: 16, weight: .bold, design: .rounded))
                            }
                            .foregroundStyle(.white)
                            .frame(maxWidth: .infinity).frame(height: 54)
                            .modifier(GlassSurface(shape: Capsule(), tint: tint, opacity: 0.34))
                        }
                        .buttonStyle(.plain)

                        Button {
                            showRegister = true
                        } label: {
                            Text("Создать аккаунт")
                                .font(.system(size: 16, weight: .bold, design: .rounded))
                                .foregroundStyle(.white)
                                .frame(maxWidth: .infinity).frame(height: 54)
                                .modifier(GlassSurface(shape: Capsule(), tint: .white, opacity: 0.1))
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 20)
                .padding(.bottom, 40)
            }
            .scrollIndicators(.hidden)
        }
        .fullScreenCover(isPresented: $showLogin) {
            MangaLibWebScreen(startURL: "https://auth.lib.social/auth/login")
        }
        .fullScreenCover(isPresented: $showRegister) {
            MangaLibWebScreen(startURL: "https://auth.lib.social/auth/registration")
        }
    }
}

struct MangaLibWebScreen: View {
    let startURL: String
    @Environment(\.dismiss) private var dismiss
    @State private var message = ""

    var body: some View {
        NavigationStack {
            ZStack {
                MangaLibWebView(startURL: startURL) { token, name in
                    MangaLibSession.shared.save(token: token, userName: name)
                    dismiss()
                } onMessage: { text in
                    message = text
                }
                if !message.isEmpty {
                    VStack {
                        Spacer()
                        Text(message)
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 16).padding(.vertical, 10)
                            .modifier(GlassSurface(shape: Capsule(), tint: .black, opacity: 0.4))
                            .padding(.bottom, 20)
                    }
                }
            }
            .ignoresSafeArea(edges: .bottom)
            .navigationTitle("MangaLib")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Закрыть") { dismiss() }
                        .foregroundStyle(.white)
                }
            }
            .toolbarBackground(.black.opacity(0.8), for: .navigationBar)
            .toolbarBackground(.visible, for: .navigationBar)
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
        let webView = WKWebView(frame: .zero, configuration: config)
        webView.navigationDelegate = context.coordinator
        webView.customUserAgent = "Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Mobile/15E148 Safari/604.1"
        webView.isOpaque = false
        webView.backgroundColor = .black
        if let url = URL(string: startURL) {
            webView.load(URLRequest(url: url))
        }
        return webView
    }

    func updateUIView(_ webView: WKWebView, context: Context) {}

    final class Coordinator: NSObject, WKNavigationDelegate {
        let onToken: (String, String) -> Void
        let onMessage: (String) -> Void
        private var finished = false

        init(onToken: @escaping (String, String) -> Void, onMessage: @escaping (String) -> Void) {
            self.onToken = onToken
            self.onMessage = onMessage
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            guard !finished else { return }
            let url = webView.url?.absoluteString ?? ""
            if url.contains("mangalib.me") || url.contains("auth.lib.social") {
                webView.evaluateJavaScript("localStorage.getItem('auth') || localStorage.getItem('auth_token') || ''") { [weak self] result, _ in
                    guard let self else { return }
                    if let raw = result as? String, !raw.isEmpty, let parsed = self.parseAuth(raw) {
                        self.finished = true
                        DispatchQueue.main.async { self.onToken(parsed.0, parsed.1) }
                    } else {
                        DispatchQueue.main.async { self.onMessage("Войди в аккаунт. После входа окно закроется само.") }
                    }
                }
            }
        }

        func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
            onMessage("Нет связи со страницей входа")
        }

        private func parseAuth(_ raw: String) -> (String, String)? {
            guard let data = raw.data(using: .utf8),
                  let obj = try? JSONSerialization.jsonObject(with: data) else { return nil }
            let token = findString(in: obj, keys: ["access_token", "accessToken", "token"])
            guard let token, !token.isEmpty else { return nil }
            let name = findString(in: obj, keys: ["username", "nickname", "login", "name"]) ?? "MangaLib"
            return (token, name)
        }

        private func findString(in any: Any, keys: [String]) -> String? {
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
}
