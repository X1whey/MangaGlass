import Foundation

enum APIError: Error {
    case badURL
    case network
    case decode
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
            let title = titleMap["en"] ?? titleMap["ja"] ?? titleMap.values.first ?? "Без названия"
            let altMap = attrs["altTitles"] as? [[String: String]] ?? []
            let alt = altMap.compactMap { $0.values.first }.first(where: { $0 != title }) ?? ""
            let descMap = attrs["description"] as? [String: String] ?? [:]
            let desc = cleanHTML(descMap["en"] ?? descMap["ru"] ?? descMap.values.first ?? "")
            let year = (attrs["year"] as? Int).map { String($0) } ?? ""
            let tags = attrs["tags"] as? [[String: Any]] ?? []
            let genres = tags.compactMap { ($0["attributes"] as? [String: Any])?["name"] as? [String: String] }.compactMap { $0["en"] }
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
        var comps = URLComponents(string: "\(base)/manga/\(mangaId)/feed")!
        comps.queryItems = [
            URLQueryItem(name: "limit", value: "200"),
            URLQueryItem(name: "translatedLanguage[]", value: "en"),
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
