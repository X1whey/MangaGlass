import Foundation

enum APIError: LocalizedError {
    case badURL
    case network
    case decode
    case restricted

    var errorDescription: String? {
        switch self {
        case .restricted: return "Глава доступна только по аккаунту или платная. Войди в MangaLib или выбери другую главу."
        default: return "Не получилось загрузить данные."
        }
    }
}

@MainActor
final class MangaDexAPI {
    static let shared = MangaDexAPI()
    private let base = "https://api.mangadex.org"

    private func get(_ url: URL) async throws -> Data {
        var req = URLRequest(url: url)
        req.setValue("MangaGlass/1.0 (iOS; https://github.com/X1whey/MangaGlass)", forHTTPHeaderField: "User-Agent")
        req.timeoutInterval = 25
        let (data, resp) = try await URLSession.shared.data(for: req)
        guard let http = resp as? HTTPURLResponse, (200..<300).contains(http.statusCode) else { throw APIError.network }
        return data
    }

    func search(mode: AppMode, query: String) async throws -> [MediaItem] {
        var comps = URLComponents(string: "\(base)/manga")!
        var items: [URLQueryItem] = [
            URLQueryItem(name: "limit", value: "24"),
            URLQueryItem(name: "includes[]", value: "cover_art"),
            URLQueryItem(name: "includes[]", value: "author"),
            URLQueryItem(name: "hasAvailableChapters", value: "true"),
            URLQueryItem(name: "order[followedCount]", value: query.isEmpty ? "desc" : "relevance"),
            URLQueryItem(name: "locales[]", value: "ru"),
        ]
        if query.isEmpty == false { items.append(URLQueryItem(name: "title", value: query)) }
        if mode == .hentai {
            items.append(URLQueryItem(name: "contentRating[]", value: "porn"))
            items.append(URLQueryItem(name: "contentRating[]", value: "erotica"))
        } else {
            items.append(URLQueryItem(name: "contentRating[]", value: "safe"))
            items.append(URLQueryItem(name: "contentRating[]", value: "suggestive"))
        }
        comps.queryItems = items
        let data = try await get(comps.url!)
        guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let arr = json["data"] as? [[String: Any]] else { throw APIError.decode }
        var result: [MediaItem] = []
        for m in arr {
            guard let id = m["id"] as? String else { continue }
            let attrs = m["attributes"] as? [String: Any] ?? [:]
            let titleMap = attrs["title"] as? [String: String] ?? [:]
            let title = titleMap["ru"] ?? titleMap["en"] ?? titleMap["ja"] ?? titleMap.values.first ?? "Без названия"
            let altMap = attrs["altTitles"] as? [[String: String]] ?? []
            let alt = altMap.compactMap { $0.values.first }.first(where: { $0 != title }) ?? ""
            let descMap = attrs["description"] as? [String: String] ?? [:]
            let desc = cleanHTML(descMap["ru"] ?? descMap["en"] ?? descMap.values.first ?? "")
            let year = (attrs["year"] as? Int).map { String($0) } ?? ""
            let tags = attrs["tags"] as? [[String: Any]] ?? []
            let genres = tags.compactMap { ($0["attributes"] as? [String: Any])?["name"] as? [String: String] }.compactMap { $0["ru"] ?? $0["en"] }
            var cover: URL?
            var author = ""
            let rels = m["relationships"] as? [[String: Any]] ?? []
            for r in rels {
                let type = r["type"] as? String ?? ""
                if type == "cover_art", let a = r["attributes"] as? [String: Any], let file = a["fileName"] as? String {
                    cover = URL(string: "https://uploads.mangadex.org/covers/\(id)/\(file).512.jpg")
                }
                if type == "author", let a = r["attributes"] as? [String: Any], let name = a["name"] as? String {
                    author = name
                }
            }
            let status = attrs["status"] as? String ?? ""
            let sub = [author, year, status].filter { !$0.isEmpty }.joined(separator: " · ")
            result.append(MediaItem(id: id, title: title, subtitle: sub.isEmpty ? alt : sub, cover: cover, banner: cover, synopsis: desc, genres: Array(genres.prefix(6)), score: nil, year: year, extra: "", link: nil, isAnime: false))
        }
        return result
    }

    func chapters(mangaId: String, hentai: Bool) async throws -> [ChapterItem] {
        let ru = try await chapters(mangaId: mangaId, language: "ru")
        if !ru.isEmpty { return ru }
        return try await chapters(mangaId: mangaId, language: "en")
    }

    private func chapters(mangaId: String, language: String) async throws -> [ChapterItem] {
        var comps = URLComponents(string: "\(base)/manga/\(mangaId)/feed")!
        comps.queryItems = [
            URLQueryItem(name: "limit", value: "200"),
            URLQueryItem(name: "translatedLanguage[]", value: language),
            URLQueryItem(name: "includes[]", value: "scanlation_group"),
            URLQueryItem(name: "order[volume]", value: "desc"),
            URLQueryItem(name: "order[chapter]", value: "desc"),
        ]
        let data = try await get(comps.url!)
        guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let arr = json["data"] as? [[String: Any]] else { throw APIError.decode }
        var result: [ChapterItem] = []
        for c in arr {
            let id = c["id"] as? String ?? ""
            let attrs = c["attributes"] as? [String: Any] ?? [:]
            let num = attrs["chapter"] as? String ?? ""
            let title = attrs["title"] as? String ?? ""
            let pages = attrs["pages"] as? Int ?? 0
            let lang = attrs["translatedLanguage"] as? String ?? "en"
            var group = ""
            let rels = c["relationships"] as? [[String: Any]] ?? []
            if let g = rels.first(where: { ($0["type"] as? String) == "scanlation_group" }), let ga = g["attributes"] as? [String: Any], let name = ga["name"] as? String { group = name }
            guard pages > 0 else { continue }
            result.append(ChapterItem(id: id, number: num, title: title, group: group, pages: pages, language: lang))
        }
        return result
    }

    func pages(chapterId: String, saver: Bool = false) async throws -> [URL] {
        let data = try await get(URL(string: "\(base)/at-home/server/\(chapterId)")!)
        let server = try JSONDecoder().decode(PageServer.self, from: data)
        let files = saver ? server.chapter.dataSaver : server.chapter.data
        let quality = saver ? "data-saver" : "data"
        return files.compactMap { URL(string: "\(server.baseUrl)/\(quality)/\(server.chapter.hash)/\($0)") }
    }
}

@MainActor
final class AniListAPI {
    static let shared = AniListAPI()
    private let endpoint = URL(string: "https://graphql.anilist.co")!

    private func gqlRequest(_ q: String, variables: [String: Any]) async throws -> Data {
        var req = URLRequest(url: endpoint)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue("MangaGlass/1.0", forHTTPHeaderField: "User-Agent")
        req.httpBody = try JSONSerialization.data(withJSONObject: ["query": q, "variables": variables])
        req.timeoutInterval = 25
        let (data, resp) = try await URLSession.shared.data(for: req)
        guard let http = resp as? HTTPURLResponse, (200..<300).contains(http.statusCode) else { throw APIError.network }
        return data
    }

    private let fields = """
    id title { romaji english native } coverImage { large extraLarge } bannerImage description(asHtml: false) episodes averageScore genres seasonYear format status siteUrl studios { edges { node { name } } }
    """

    func search(query: String) async throws -> [MediaItem] {
        let gql = "query ($search: String) { Page(page: 1, perPage: 30) { media(search: $search, type: ANIME, sort: [TRENDING_DESC, POPULARITY_DESC]) { \(fields) } } }"
        let data = try await gqlRequest(gql, variables: ["search": query])
        let res = try JSONDecoder().decode(AniListResponse<AniListPage>.self, from: data)
        return res.data.Page.media.map(mapMedia)
    }

    func details(id: Int) async throws -> MediaItem? {
        let gql = "query ($id: Int) { Media(id: $id, type: ANIME) { \(fields) } }"
        let data = try await gqlRequest(gql, variables: ["id": id])
        guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any], let d = json["data"] as? [String: Any], let m = d["Media"] else { return nil }
        let raw = try JSONSerialization.data(withJSONObject: m)
        let media = try JSONDecoder().decode(AniListMedia.self, from: raw)
        return mapMedia(media)
    }

    private func mapMedia(_ m: AniListMedia) -> MediaItem {
        let title = m.title?.english ?? m.title?.romaji ?? m.title?.native ?? "Без названия"
        let cover = URL(string: m.coverImage?.extraLarge ?? m.coverImage?.large ?? "")
        let banner = URL(string: m.bannerImage ?? "")
        let studio = m.studios?.edges?.compactMap { $0.node?.name }.first ?? ""
        let sub = [studio, m.seasonYear.map { String($0) } ?? "", m.format ?? ""].filter { !$0.isEmpty }.joined(separator: " · ")
        let extra = [m.episodes.map { "\($0) эп." } ?? "", m.averageScore.map { "★ \($0)" } ?? "", m.status ?? ""].filter { !$0.isEmpty }.joined(separator: " · ")
        return MediaItem(id: String(m.id), title: title, subtitle: sub, cover: cover, banner: banner ?? cover, synopsis: cleanHTML(m.description ?? ""), genres: m.genres ?? [], score: m.averageScore, year: m.seasonYear.map { String($0) } ?? "", extra: extra, link: URL(string: m.siteUrl ?? ""), isAnime: true)
    }
}


@MainActor
final class MangaLibAPI {
    static let shared = MangaLibAPI()
    private let base = "https://api.lib.social/api"

    private func siteInfo(_ mode: AppMode) -> (id: Int, referer: String, imageBase: String) {
        if mode == .hentai {
            return (4, "https://hentailib.me/", "https://img3h.hentaicdn.org")
        }
        return (1, "https://mangalib.me/", "https://img3.cdnlibs.org")
    }

    private func get(_ url: URL, mode: AppMode) async throws -> Data {
        let info = siteInfo(mode)
        var req = URLRequest(url: url)
        req.setValue(String(info.id), forHTTPHeaderField: "Site-Id")
        req.setValue(info.referer, forHTTPHeaderField: "Referer")
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        req.setValue("ru-RU,ru;q=0.9", forHTTPHeaderField: "Accept-Language")
        req.setValue("Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Mobile/15E148 Safari/604.1", forHTTPHeaderField: "User-Agent")
        let token = MangaLibSession.shared.token
        if !token.isEmpty {
            req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }
        req.timeoutInterval = 25
        let (data, resp) = try await URLSession.shared.data(for: req)
        guard let http = resp as? HTTPURLResponse, (200..<300).contains(http.statusCode) else { throw APIError.network }
        if let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let d = obj["data"] as? [String: Any],
           let toast = d["toast"] as? [String: Any],
           (toast["message"] as? String) == "Not Found" {
            throw APIError.decode
        }
        return data
    }

    func search(mode: AppMode, query: String, page: Int = 1) async throws -> [MediaItem] {
        var comps = URLComponents(string: "\(base)/manga")!
        let site = siteInfo(mode).id
        var items: [URLQueryItem] = [
            URLQueryItem(name: "site_id[]", value: String(site)),
            URLQueryItem(name: "page", value: String(page))
        ]
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        if !q.isEmpty { items.append(URLQueryItem(name: "q", value: q)) }
        comps.queryItems = items
        let data = try await get(comps.url!, mode: mode)
        guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let arr = json["data"] as? [[String: Any]] else { throw APIError.decode }
        return arr.compactMap { mapItem($0) }
    }

    func details(slug: String, mode: AppMode) async throws -> MediaItem? {
        var comps = URLComponents(string: "\(base)/manga/\(slug)")!
        comps.queryItems = [
            URLQueryItem(name: "fields[]", value: "summary"),
            URLQueryItem(name: "fields[]", value: "genres"),
            URLQueryItem(name: "fields[]", value: "authors")
        ]
        let data = try await get(comps.url!, mode: mode)
        guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let d = json["data"] as? [String: Any] else { return nil }
        var item = mapItem(d)
        guard var mapped = item else { return nil }
        let summary = extractText(d["summary"])
        let genres = (d["genres"] as? [[String: Any]] ?? []).compactMap { $0["name"] as? String }
        let authors = (d["authors"] as? [[String: Any]] ?? []).compactMap { ($0["rus_name"] as? String) ?? ($0["name"] as? String) }
        let status = (d["status"] as? [String: Any])?["label"] as? String ?? ""
        let type = (d["type"] as? [String: Any])?["label"] as? String ?? ""
        let sub = [authors.joined(separator: ", "), mapped.year, type, status].filter { !$0.isEmpty }.joined(separator: " · ")
        mapped = MediaItem(id: mapped.id, title: mapped.title, subtitle: sub.isEmpty ? mapped.subtitle : sub, cover: mapped.cover, banner: mapped.banner, synopsis: summary, genres: genres, score: mapped.score, year: mapped.year, extra: mapped.extra, link: mapped.link, isAnime: false)
        item = mapped
        return item
    }

    func chapters(slug: String, mode: AppMode) async throws -> [ChapterItem] {
        let url = URL(string: "\(base)/manga/\(slug)/chapters")!
        let data = try await get(url, mode: mode)
        guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let arr = json["data"] as? [[String: Any]] else { throw APIError.decode }
        var result: [ChapterItem] = []
        for c in arr {
            let volume = c["volume"] as? String ?? ""
            let number = c["number"] as? String ?? ""
            let name = c["name"] as? String ?? ""
            let branches = c["branches"] as? [[String: Any]] ?? []
            let chosen = branches.first(where: { ($0["branch_id"] as? Int) != nil })
            let branchId = chosen?["branch_id"] as? Int
            let teams: [[String: Any]] = (chosen?["teams"] as? [[String: Any]]) ?? (branches.first?["teams"] as? [[String: Any]]) ?? []
            let team = teams.compactMap { $0["name"] as? String }.joined(separator: ", ")
            let id = "\(slug)|\(volume)|\(number)|\(branchId.map(String.init) ?? "0")"
            result.append(ChapterItem(id: id, number: number.isEmpty ? "?" : number, title: name, group: team, pages: 0, language: "RU", volume: volume, branchId: branchId))
        }
        return result.reversed()
    }

    func pages(slug: String, volume: String, number: String, branchId: Int?, mode: AppMode) async throws -> [URL] {
        var comps = URLComponents(string: "\(base)/manga/\(slug)/chapter")!
        var items = [URLQueryItem(name: "volume", value: volume), URLQueryItem(name: "number", value: number)]
        if let branchId { items.append(URLQueryItem(name: "branch_id", value: String(branchId))) }
        comps.queryItems = items
        let data = try await get(comps.url!, mode: mode)
        guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let d = json["data"] as? [String: Any] else { throw APIError.decode }
        if let restricted = d["restricted_view"] as? [String: Any], (restricted["is_open"] as? Bool) == false { throw APIError.restricted }
        guard let rawPages = d["pages"] as? [[String: Any]] else { throw APIError.restricted }
        let base = siteInfo(mode).imageBase
        return rawPages.compactMap { p in
            guard let raw = p["url"] as? String else { return nil }
            var path = raw
            if path.hasPrefix("//") { path = String(path.dropFirst(2)) }
            if path.hasPrefix("/") { path = String(path.dropFirst()) }
            return URL(string: base + "/" + path)
        }
    }

    private func mapItem(_ m: [String: Any]) -> MediaItem? {
        let slug = m["slug_url"] as? String ?? ""
        guard !slug.isEmpty else { return nil }
        let title = (m["rus_name"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? (m["name"] as? String) ?? (m["eng_name"] as? String) ?? "Без названия"
        let alt = m["eng_name"] as? String ?? ""
        let coverDict = m["cover"] as? [String: Any] ?? [:]
        let cover = URL(string: (coverDict["default"] as? String) ?? (coverDict["thumbnail"] as? String) ?? "")
        let type = (m["type"] as? [String: Any])?["label"] as? String ?? ""
        let status = (m["status"] as? [String: Any])?["label"] as? String ?? ""
        let year = (m["releaseDateString"] as? String) ?? ""
        let rating = m["rating"] as? [String: Any]
        let avg = rating?["averageFormated"] as? String ?? ""
        let score = Double(rating?["average"] as? String ?? "")
        let sub = [title == alt ? "" : alt, type, status, year].filter { !$0.isEmpty }.joined(separator: " · ")
        let extra = [avg.isEmpty ? "" : "★ \(avg)", year, status].filter { !$0.isEmpty }.joined(separator: " · ")
        return MediaItem(id: slug, title: title, subtitle: sub, cover: cover, banner: cover, synopsis: "", genres: [], score: score.map { Int(($0 * 10).rounded()) }, year: year, extra: extra, link: nil, isAnime: false)
    }

    private func extractText(_ any: Any?) -> String {
        guard let any else { return "" }
        if let s = any as? String { return cleanHTML(s) }
        if let dict = any as? [String: Any] {
            if let text = dict["text"] as? String { return text }
            if let content = dict["content"] as? [Any] {
                return content.map { extractText($0) }.filter { !$0.isEmpty }.joined(separator: "\n")
            }
        }
        if let arr = any as? [Any] {
            return arr.map { extractText($0) }.filter { !$0.isEmpty }.joined(separator: "\n")
        }
        return ""
    }
}
