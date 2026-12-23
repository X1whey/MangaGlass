import SwiftUI
import Foundation

// MARK: - MangaLib account data

struct MangaLibProfileData {
    var id: String
    var username: String
    var email: String
    var avatarURL: URL?
    var balance: String
    var premium: Bool
    var bookmarksCount: Int
}

struct MangaLibFolder: Identifiable, Hashable {
    let id: Int
    let name: String
    let count: Int
}

enum MangaLibAccountAPI {
    static let base = "https://api.lib.social/api"
    static let userAgent = MangaLibOAuth.userAgent

    private static func send(_ path: String, query: [URLQueryItem] = [], token: String) async throws -> (Int, Any) {
        var comps = URLComponents(string: base + path)!
        if !query.isEmpty { comps.queryItems = query }
        guard let url = comps.url else { throw APIError.badURL }
        var req = URLRequest(url: url)
        req.setValue("1", forHTTPHeaderField: "Site-Id")
        req.setValue("https://mangalib.me/", forHTTPHeaderField: "Referer")
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        req.setValue("ru-RU,ru;q=0.9", forHTTPHeaderField: "Accept-Language")
        req.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        if !token.isEmpty { req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization") }
        req.timeoutInterval = 25
        let (data, resp) = try await URLSession.shared.data(for: req)
        let status = (resp as? HTTPURLResponse)?.statusCode ?? 0
        let json = (try? JSONSerialization.jsonObject(with: data)) ?? [:]
        return (status, json)
    }

    private static func authorizedGet(_ path: String, query: [URLQueryItem] = [], token: String) async throws -> Any {
        var (status, json) = try await send(path, query: query, token: token)
        if status == 401 {
            let refresh = MangaLibSession.shared.refreshToken
            if !refresh.isEmpty, let fresh = try? await MangaLibOAuth.refresh(refreshToken: refresh), !fresh.access.isEmpty {
                await MainActor.run { MangaLibSession.shared.update(token: fresh.access, refreshToken: fresh.refresh) }
                (status, json) = try await send(path, query: query, token: fresh.access)
            }
        }
        if !(200..<300).contains(status) {
            if status == 401 {
                throw MangaLibAuthError(message: "Сессия MangaLib истекла. Выйди из профиля и войди снова.")
            }
            let msg = MGJSON.findString(in: json, keys: ["message", "error_description"]) ?? "MangaLib ответил ошибкой (\(status)). Попробуй ещё раз."
            throw MangaLibAuthError(message: msg)
        }
        return json
    }

    static func profile(token: String) async throws -> MangaLibProfileData {
        let json = try await authorizedGet("/auth/me", token: token)
        let root = json as? [String: Any] ?? [:]
        let d = root["data"] as? [String: Any] ?? root
        let id = MGJSON.str(d["id"]) ?? ""
        let username = MGJSON.str(d["username"]) ?? MGJSON.str(d["name"]) ?? ""
        let email = MGJSON.str(d["email"]) ?? ""
        var avatar: URL?
        if let a = d["avatar"] as? [String: Any], let u = MGJSON.str(a["url"]) {
            avatar = URL(string: u)
        } else if let a = MGJSON.str(d["avatar"]) {
            avatar = URL(string: a)
        }
        if avatar == nil, let a = MGJSON.str(d["avatar_url"]) {
            avatar = URL(string: a)
        }
        var balance = ""
        if let b = d["balance"] {
            balance = MGJSON.str(b) ?? ""
        }
        var premium = false
        if let p = d["premium"] as? Bool {
            premium = p
        } else if let p = d["premium"] as? [String: Any] {
            if let b = p["enabled"] as? Bool { premium = b }
            else if let b = p["is_active"] as? Bool { premium = b }
            else { premium = (MGJSON.int(p["id"]) ?? 0) > 0 }
        } else if let p = d["premium"] {
            premium = (MGJSON.int(p) ?? 0) > 0
        }
        var count = 0
        if let bm = d["bookmarks"] as? [String: Any], let c = MGJSON.int(bm["count"]) {
            count = c
        } else if let c = MGJSON.int(d["bookmarks_count"]) {
            count = c
        }
        return MangaLibProfileData(id: id, username: username, email: email, avatarURL: avatar, balance: balance, premium: premium, bookmarksCount: count)
    }

    static func folders(token: String, userId: String) async throws -> [MangaLibFolder] {
        let json = try await authorizedGet("/bookmarks/folder/\(userId)", token: token)
        let root = json as? [String: Any] ?? [:]
        var arr: [[String: Any]] = []
        if let a = root["data"] as? [[String: Any]] {
            arr = a
        } else if let d = root["data"] as? [String: Any] {
            if let a = d["folders"] as? [[String: Any]] { arr = a }
            else if let a = d.values.compactMap({ $0 as? [[String: Any]] }).first { arr = a }
        } else if let a = root["folders"] as? [[String: Any]] {
            arr = a
        }
        return arr.compactMap { f in
            guard let id = MGJSON.int(f["id"]) else { return nil }
            let name = MGJSON.str(f["name"]) ?? "Список \(id)"
            let count = MGJSON.int(f["count"]) ?? 0
            return MangaLibFolder(id: id, name: name, count: count)
        }
    }

    static func bookmarks(token: String, userId: String, status: Int, page: Int = 1) async throws -> [MediaItem] {
        let query = [
            URLQueryItem(name: "user_id", value: userId),
            URLQueryItem(name: "status", value: String(status)),
            URLQueryItem(name: "page", value: String(page))
        ]
        let json = try await authorizedGet("/bookmarks", query: query, token: token)
        let root = json as? [String: Any] ?? [:]
        var arr: [[String: Any]] = []
        if let a = root["data"] as? [[String: Any]] {
            arr = a
        } else if let d = root["data"] as? [String: Any], let a = d["items"] as? [[String: Any]] {
            arr = a
        }
        return arr.compactMap { entry in
            let media = (entry["media"] as? [String: Any]) ?? entry
            return mapBookmark(media)
        }
    }

    private static func mapBookmark(_ m: [String: Any]) -> MediaItem? {
        let slug = MGJSON.str(m["slug_url"]) ?? MGJSON.str(m["slug"]) ?? ""
        guard !slug.isEmpty else { return nil }
        let title = (MGJSON.str(m["rus_name"]).flatMap { $0.isEmpty ? nil : $0 }) ?? MGJSON.str(m["name"]) ?? MGJSON.str(m["eng_name"]) ?? "Без названия"
        let alt = MGJSON.str(m["eng_name"]) ?? ""
        var cover: URL?
        if let c = m["cover"] as? [String: Any] {
            cover = URL(string: MGJSON.str(c["default"]) ?? MGJSON.str(c["thumbnail"]) ?? "")
        } else if let c = MGJSON.str(m["cover"]) {
            cover = URL(string: c)
        }
        let type = (m["type"] as? [String: Any]).flatMap { MGJSON.str($0["label"]) } ?? ""
        let status = (m["status"] as? [String: Any]).flatMap { MGJSON.str($0["label"]) } ?? ""
        let year = MGJSON.str(m["releaseDateString"]) ?? ""
        let sub = [title == alt ? "" : alt, type, status, year].filter { !$0.isEmpty }.joined(separator: " · ")
        return MediaItem(id: slug, title: title, subtitle: sub, cover: cover, banner: cover, synopsis: "", genres: [], score: nil, year: year, extra: "", link: nil, isAnime: false)
    }
}

// MARK: - Profile UI

struct MangaLibProfileView: View {
    @ObservedObject var session = MangaLibSession.shared
    @State private var profile: MangaLibProfileData?
    @State private var folders: [MangaLibFolder] = []
    @State private var selectedFolder: Int?
    @State private var bookmarks: [MediaItem] = []
    @State private var loading = false
    @State private var loadingBookmarks = false
    @State private var errorText = ""

    private let tint = Color(red: 0.37, green: 0.36, blue: 0.9)

    var body: some View {
        VStack(spacing: 14) {
            profileCard
            if !folders.isEmpty { folderChips }
            if loadingBookmarks {
                ProgressView().tint(.white).padding(.vertical, 18)
            } else if !bookmarks.isEmpty {
                bookmarkList
            } else if profile != nil && errorText.isEmpty {
                Text("В этом списке пока пусто")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(.white.opacity(0.5))
                    .padding(.vertical, 14)
            }
            if !errorText.isEmpty {
                VStack(spacing: 10) {
                    Text(errorText)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(Color(red: 1.0, green: 0.45, blue: 0.45))
                        .multilineTextAlignment(.center)
                    Button {
                        Task { await load() }
                    } label: {
                        Text("Обновить")
                            .font(.system(size: 14, weight: .bold, design: .rounded))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 22).frame(height: 42)
                            .modifier(GlassSurface(shape: Capsule(), tint: tint, opacity: 0.35))
                    }
                    .buttonStyle(.plain)
                }
                .padding(.vertical, 6)
            }
            linksCard
            logoutButton
        }
        .task { await load() }
        .onChange(of: selectedFolder) { _, _ in
            Task { await loadBookmarks() }
        }
    }

    private var displayName: String {
        if let name = profile?.username, !name.isEmpty { return name }
        return session.userName.isEmpty ? "MangaLib" : session.userName
    }

    private var profileCard: some View {
        VStack(spacing: 16) {
            HStack(spacing: 16) {
                ZStack {
                    Circle().fill(tint.opacity(0.35)).frame(width: 76, height: 76)
                    if let url = profile?.avatarURL {
                        AsyncImage(url: url) { phase in
                            if case .success(let img) = phase {
                                img.resizable().scaledToFill()
                            } else {
                                Text(String(displayName.prefix(1)).uppercased())
                                    .font(.system(size: 32, weight: .bold, design: .rounded))
                                    .foregroundStyle(.white)
                            }
                        }
                        .frame(width: 76, height: 76)
                        .clipShape(Circle())
                    } else {
                        Text(String(displayName.prefix(1)).uppercased())
                            .font(.system(size: 32, weight: .bold, design: .rounded))
                            .foregroundStyle(.white)
                    }
                }
                VStack(alignment: .leading, spacing: 5) {
                    Text(displayName)
                        .font(.system(size: 22, weight: .bold, design: .rounded))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                    if let id = profile?.id, !id.isEmpty {
                        Text("MangaLib ID \(id)")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(.white.opacity(0.55))
                    }
                    if let email = profile?.email, !email.isEmpty {
                        Text(email)
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(.white.opacity(0.55))
                            .lineLimit(1)
                    }
                    if profile?.premium == true {
                        Text("Premium")
                            .font(.system(size: 11, weight: .bold, design: .rounded))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 9).padding(.vertical, 4)
                            .background(Capsule().fill(Color.orange.opacity(0.45)))
                    }
                }
                Spacer()
            }
            if loading && profile == nil {
                ProgressView().tint(.white)
            }
            if let profile {
                HStack(spacing: 10) {
                    statBox(title: "Закладки", value: "\(profile.bookmarksCount)")
                    if !profile.balance.isEmpty {
                        statBox(title: "Баланс", value: profile.balance)
                    }
                    statBox(title: "Статус", value: profile.premium ? "Premium" : "Аккаунт")
                }
            }
        }
        .padding(20)
        .frame(maxWidth: .infinity)
        .modifier(GlassSurface(shape: RoundedRectangle(cornerRadius: 28, style: .continuous), tint: tint, opacity: 0.18))
    }

    private func statBox(title: String, value: String) -> some View {
        VStack(spacing: 4) {
            Text(value)
                .font(.system(size: 17, weight: .bold, design: .rounded))
                .foregroundStyle(.white)
                .lineLimit(1)
                .minimumScaleFactor(0.6)
            Text(title)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.white.opacity(0.55))
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 12)
        .modifier(GlassSurface(shape: RoundedRectangle(cornerRadius: 18, style: .continuous), tint: .white, opacity: 0.07))
    }

    private var folderChips: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 8) {
                ForEach(folders) { folder in
                    Button {
                        withAnimation(.spring(response: 0.3, dampingFraction: 0.85)) {
                            selectedFolder = folder.id
                        }
                    } label: {
                        HStack(spacing: 6) {
                            Text(folder.name)
                                .font(.system(size: 13, weight: .bold, design: .rounded))
                            if folder.count > 0 {
                                Text("\(folder.count)")
                                    .font(.system(size: 11, weight: .bold, design: .rounded))
                                    .opacity(0.7)
                            }
                        }
                        .foregroundStyle(selectedFolder == folder.id ? .white : .white.opacity(0.65))
                        .padding(.horizontal, 14)
                        .frame(height: 38)
                        .modifier(GlassSurface(shape: Capsule(), tint: tint, opacity: selectedFolder == folder.id ? 0.45 : 0.08))
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 2)
        }
        .scrollIndicators(.hidden)
    }

    private var bookmarkList: some View {
        LazyVStack(spacing: 10) {
            ForEach(bookmarks) { item in
                NavigationLink(value: item) {
                    HStack(spacing: 12) {
                        AsyncImage(url: item.cover) { phase in
                            if case .success(let img) = phase { img.resizable().scaledToFill() }
                            else { Rectangle().fill(.white.opacity(0.08)) }
                        }
                        .frame(width: 52, height: 72)
                        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                        VStack(alignment: .leading, spacing: 4) {
                            Text(item.title)
                                .font(.system(size: 15, weight: .bold, design: .rounded))
                                .foregroundStyle(.white)
                                .lineLimit(2)
                                .multilineTextAlignment(.leading)
                            if !item.subtitle.isEmpty {
                                Text(item.subtitle)
                                    .font(.system(size: 12, weight: .medium))
                                    .foregroundStyle(.white.opacity(0.55))
                                    .lineLimit(1)
                            }
                        }
                        Spacer()
                        Image(systemName: "chevron.right")
                            .font(.system(size: 12, weight: .bold))
                            .foregroundStyle(.white.opacity(0.35))
                    }
                    .padding(12)
                    .modifier(GlassSurface(shape: RoundedRectangle(cornerRadius: 22, style: .continuous), tint: .white, opacity: 0.07))
                }
                .buttonStyle(.plain)
            }
        }
    }

    private var linksCard: some View {
        VStack(spacing: 0) {
            Link(destination: URL(string: "https://t.me/mangalib_help_bot")!) {
                linkRow(icon: "questionmark.bubble.fill", title: "Поддержка MangaLib", color: Color(red: 0.25, green: 0.65, blue: 1.0))
            }
            .buttonStyle(.plain)
            Divider().overlay(Color.white.opacity(0.1)).padding(.leading, 54)
            Link(destination: URL(string: "https://mangalib.me")!) {
                linkRow(icon: "safari.fill", title: "Сайт MangaLib", color: Color(red: 0.3, green: 0.82, blue: 0.35))
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 16)
        .modifier(GlassSurface(shape: RoundedRectangle(cornerRadius: 24, style: .continuous), tint: .white, opacity: 0.07))
    }

    private func linkRow(icon: String, title: String, color: Color) -> some View {
        HStack(spacing: 12) {
            Image(systemName: icon)
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(color)
                .frame(width: 26)
            Text(title)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(.white)
            Spacer()
            Image(systemName: "arrow.up.right")
                .font(.system(size: 12, weight: .bold))
                .foregroundStyle(.white.opacity(0.4))
        }
        .frame(height: 52)
    }

    private var logoutButton: some View {
        Button {
            session.logout()
            profile = nil
            folders = []
            bookmarks = []
            selectedFolder = nil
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

    private func load() async {
        guard session.isLoggedIn, !loading else { return }
        await MainActor.run {
            loading = true
            errorText = ""
        }
        do {
            let p = try await MangaLibAccountAPI.profile(token: session.token)
            await MainActor.run {
                profile = p
                if !p.username.isEmpty {
                    session.save(token: session.token, refreshToken: session.refreshToken, userName: p.username)
                }
                if !p.id.isEmpty {
                    session.saveUserId(p.id)
                }
            }
            let uid = p.id.isEmpty ? session.userId : p.id
            if !uid.isEmpty {
                let fs = try? await MangaLibAccountAPI.folders(token: session.token, userId: uid)
                await MainActor.run {
                    folders = fs ?? []
                    if selectedFolder == nil || !(folders.contains(where: { $0.id == selectedFolder })) {
                        selectedFolder = folders.first(where: { $0.count > 0 })?.id ?? folders.first?.id
                    }
                }
                await loadBookmarks()
            }
            await MainActor.run { loading = false }
        } catch {
            await MainActor.run {
                loading = false
                errorText = error.localizedDescription
            }
        }
    }

    private func loadBookmarks() async {
        guard session.isLoggedIn, let status = selectedFolder else { return }
        let uid = (profile?.id ?? "").isEmpty ? session.userId : (profile?.id ?? "")
        guard !uid.isEmpty else { return }
        await MainActor.run { loadingBookmarks = true }
        do {
            let items = try await MangaLibAccountAPI.bookmarks(token: session.token, userId: uid, status: status)
            await MainActor.run {
                bookmarks = items
                loadingBookmarks = false
            }
        } catch {
            await MainActor.run {
                bookmarks = []
                loadingBookmarks = false
            }
        }
    }
}
