import Foundation

enum AppMode: String, CaseIterable, Identifiable {
    case anime, manga, hentai
    var id: String { rawValue }
    var title: String {
        switch self {
        case .anime: return "Аниме"
        case .manga: return "Манга"
        case .hentai: return "18+"
        }
    }
    var icon: String {
        switch self {
        case .anime: return "play.tv.fill"
        case .manga: return "book.fill"
        case .hentai: return "flame.fill"
        }
    }
    var tint: [String] {
        switch self {
        case .anime: return ["#5E5CE6", "#BF5AF2", "#0A84FF"]
        case .manga: return ["#30D158", "#64D2FF", "#5E5CE6"]
        case .hentai: return ["#FF375F", "#BF5AF2", "#FF9F0A"]
        }
    }
}

struct MediaItem: Identifiable, Hashable {
    let id: String
    let title: String
    let subtitle: String
    let cover: URL?
    let banner: URL?
    let synopsis: String
    let genres: [String]
    let score: Int?
    let year: String
    let extra: String
    let link: URL?
    let isAnime: Bool

    static func == (lhs: MediaItem, rhs: MediaItem) -> Bool { lhs.id == rhs.id }
    func hash(into hasher: inout Hasher) { hasher.combine(id) }
}

struct ChapterItem: Identifiable, Hashable {
    let id: String
    let number: String
    let title: String
    let group: String
    let pages: Int
    let language: String
    let volume: String = ""
    let branchId: Int? = nil

    init(id: String, number: String, title: String, group: String, pages: Int, language: String, volume: String = "", branchId: Int? = nil) {
        self.id = id
        self.number = number
        self.title = title
        self.group = group
        self.pages = pages
        self.language = language
        self.volume = volume
        self.branchId = branchId
    }
}

struct PageServer: Decodable {
    let baseUrl: String
    let chapter: ChapterData
    struct ChapterData: Decodable {
        let hash: String
        let data: [String]
        let dataSaver: [String]
    }
}

struct AniListResponse<T: Decodable>: Decodable {
    let data: T
}

struct AniListPage: Decodable {
    let Page: AniListPageInner
}
struct AniListPageInner: Decodable {
    let media: [AniListMedia]
}
struct AniListMedia: Decodable {
    let id: Int
    let title: AniListTitle?
    let coverImage: AniListImage?
    let bannerImage: String?
    let description: String?
    let episodes: Int?
    let averageScore: Int?
    let genres: [String]?
    let seasonYear: Int?
    let format: String?
    let status: String?
    let siteUrl: String?
    let studios: AniListStudios?
}
struct AniListTitle: Decodable {
    let romaji: String?
    let english: String?
    let native: String?
}
struct AniListImage: Decodable {
    let large: String?
    let extraLarge: String?
}
struct AniListStudios: Decodable {
    let edges: [AniListStudioEdge]?
}
struct AniListStudioEdge: Decodable {
    let node: AniListStudioNode?
}
struct AniListStudioNode: Decodable {
    let name: String?
}

func cleanHTML(_ text: String) -> String {
    var s = text
    s = s.replacingOccurrences(of: "<br>", with: "\n")
    s = s.replacingOccurrences(of: "<br/>", with: "\n")
    s = s.replacingOccurrences(of: "<br />", with: "\n")
    s = s.replacingOccurrences(of: "<i>", with: "")
    s = s.replacingOccurrences(of: "</i>", with: "")
    s = s.replacingOccurrences(of: "<b>", with: "")
    s = s.replacingOccurrences(of: "</b>", with: "")
    s = s.replacingOccurrences(of: "&quot;", with: "\"")
    s = s.replacingOccurrences(of: "&amp;", with: "&")
    s = s.replacingOccurrences(of: "&#039;", with: "'")
    s = s.replacingOccurrences(of: "&mdash;", with: "—")
    s = s.replacingOccurrences(of: "&ndash;", with: "–")
    return s.trimmingCharacters(in: .whitespacesAndNewlines)
}

func colorFromHex(_ hex: String) -> [Double] {
    var h = hex.trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
    if h.count == 6 { h += "FF" }
    var value: UInt64 = 0
    Scanner(string: h).scanHexInt64(&value)
    return [Double((value >> 16) & 0xFF) / 255.0, Double((value >> 8) & 0xFF) / 255.0, Double(value & 0xFF) / 255.0, Double((value >> 24) & 0xFF) / 255.0]
}
