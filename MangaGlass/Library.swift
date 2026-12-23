import SwiftUI

struct StoredMedia: Codable, Hashable {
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

    init(item: MediaItem) {
        self.id = item.id
        self.title = item.title
        self.subtitle = item.subtitle
        self.cover = item.cover
        self.banner = item.banner
        self.synopsis = item.synopsis
        self.genres = item.genres
        self.score = item.score
        self.year = item.year
        self.extra = item.extra
        self.link = item.link
        self.isAnime = item.isAnime
    }

    var item: MediaItem {
        MediaItem(id: id, title: title, subtitle: subtitle, cover: cover, banner: banner, synopsis: synopsis, genres: genres, score: score, year: year, extra: extra, link: link, isAnime: isAnime)
    }
}

struct FavoriteEntry: Codable, Hashable, Identifiable {
    let media: StoredMedia
    let modeRaw: String
    let addedAt: Date
    var id: String { modeRaw + ":" + media.id }
    var mode: AppMode { AppMode(rawValue: modeRaw) ?? .manga }
}

struct HistoryEntry: Codable, Hashable, Identifiable {
    let media: StoredMedia
    let modeRaw: String
    let chapterId: String
    let number: String
    let title: String
    let group: String
    let pages: Int
    let language: String
    let volume: String
    let branchId: Int?
    let readAt: Date
    var id: String { modeRaw + ":" + media.id + ":" + chapterId }
    var mode: AppMode { AppMode(rawValue: modeRaw) ?? .manga }
    var route: ChapterRoute {
        ChapterRoute(chapter: ChapterItem(id: chapterId, number: number, title: title, group: group, pages: pages, language: language, volume: volume, branchId: branchId), manga: media.item, mode: mode)
    }
}

@MainActor
final class LibraryStore: ObservableObject {
    static let shared = LibraryStore()
    @Published private(set) var favorites: [FavoriteEntry] = []
    @Published private(set) var history: [HistoryEntry] = []

    private let favKey = "mg_favorites_v1"
    private let histKey = "mg_history_v1"

    private init() {
        load()
    }

    private func load() {
        let d = UserDefaults.standard
        if let data = d.data(forKey: favKey), let v = try? JSONDecoder().decode([FavoriteEntry].self, from: data) {
            favorites = v
        }
        if let data = d.data(forKey: histKey), let v = try? JSONDecoder().decode([HistoryEntry].self, from: data) {
            history = v
        }
    }

    private func persist() {
        let d = UserDefaults.standard
        if let data = try? JSONEncoder().encode(favorites) { d.set(data, forKey: favKey) }
        if let data = try? JSONEncoder().encode(history) { d.set(data, forKey: histKey) }
    }

    func isFavorite(_ item: MediaItem, mode: AppMode) -> Bool {
        let id = mode.rawValue + ":" + item.id
        return favorites.contains { $0.id == id }
    }

    func toggleFavorite(_ item: MediaItem, mode: AppMode) {
        let id = mode.rawValue + ":" + item.id
        if let idx = favorites.firstIndex(where: { $0.id == id }) {
            favorites.remove(at: idx)
        } else {
            favorites.insert(FavoriteEntry(media: StoredMedia(item: item), modeRaw: mode.rawValue, addedAt: Date()), at: 0)
        }
        persist()
    }

    func isRead(mediaId: String, mode: AppMode, chapterId: String) -> Bool {
        history.contains { $0.modeRaw == mode.rawValue && $0.media.id == mediaId && $0.chapterId == chapterId }
    }

    func readIds(mediaId: String, mode: AppMode) -> Set<String> {
        Set(history.filter { $0.modeRaw == mode.rawValue && $0.media.id == mediaId }.map { $0.chapterId })
    }

    func lastRead(mediaId: String, mode: AppMode) -> HistoryEntry? {
        history.first { $0.modeRaw == mode.rawValue && $0.media.id == mediaId }
    }

    func removeFavorite(_ entry: FavoriteEntry) {
        favorites.removeAll { $0.id == entry.id }
        persist()
    }

    func record(route: ChapterRoute, pages: Int) {
        let entry = HistoryEntry(
            media: StoredMedia(item: route.manga),
            modeRaw: route.mode.rawValue,
            chapterId: route.chapter.id,
            number: route.chapter.number,
            title: route.chapter.title,
            group: route.chapter.group,
            pages: pages,
            language: route.chapter.language,
            volume: route.chapter.volume,
            branchId: route.chapter.branchId,
            readAt: Date()
        )
        history.removeAll { $0.id == entry.id }
        history.insert(entry, at: 0)
        if history.count > 120 { history = Array(history.prefix(120)) }
        persist()
    }

    func clearHistory() {
        history = []
        persist()
    }
}

struct LibraryView: View {
    var embedded: Bool = false
    @State private var tab = 0
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var store = LibraryStore.shared
    private let columns = [GridItem(.flexible(), spacing: 14), GridItem(.flexible(), spacing: 14)]

    var body: some View {
        NavigationStack {
            ZStack {
                AnimatedBackground(mode: .manga)
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        HStack {
                            Text("Библиотека")
                                .font(.system(size: 30, weight: .bold, design: .rounded))
                                .foregroundStyle(.white)
                            Spacer()
                            if !embedded {
                                Button { dismiss() } label: {
                                    Image(systemName: "xmark")
                                        .font(.system(size: 15, weight: .bold))
                                        .foregroundStyle(.white)
                                        .frame(width: 42, height: 42)
                                        .modifier(GlassSurface(shape: Circle(), tint: .white, opacity: 0.16))
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(.horizontal, 16)
                        .padding(.top, 12)

                        HStack(spacing: 8) {
                            segment(title: "Закладки", icon: "heart.fill", index: 0)
                            segment(title: "История", icon: "clock.fill", index: 1)
                        }
                        .padding(.horizontal, 16)

                        if tab == 0 {
                            favoritesContent
                        } else {
                            historyContent
                        }
                    }
                    .padding(.bottom, 110)
                }
                .scrollIndicators(.hidden)
            }
            .navigationTitle("")
            .navigationBarTitleDisplayMode(.inline)
            .navigationDestination(for: FavoriteEntry.self) { entry in
                DetailView(item: entry.media.item, mode: entry.mode)
            }
            .navigationDestination(for: HistoryEntry.self) { entry in
                ReaderView(route: entry.route)
            }
        }
    }

    private func segment(title: String, icon: String, index: Int) -> some View {
        Button {
            withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) { tab = index }
        } label: {
            HStack(spacing: 6) {
                Image(systemName: icon).font(.system(size: 13, weight: .semibold))
                Text(title).font(.system(size: 14, weight: .semibold, design: .rounded))
            }
            .foregroundStyle(tab == index ? .white : .white.opacity(0.6))
            .frame(maxWidth: .infinity)
            .frame(height: 42)
            .modifier(GlassSurface(shape: Capsule(), tint: index == 0 ? .pink : .blue, opacity: tab == index ? 0.32 : 0.08))
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder
    private var favoritesContent: some View {
        if store.favorites.isEmpty {
            emptyState(icon: "heart", text: "Здесь появятся тайтлы, которые ты добавишь в закладки.")
        } else {
            LazyVGrid(columns: columns, spacing: 18) {
                ForEach(store.favorites) { entry in
                    NavigationLink(value: entry) {
                        ShelfCard(item: entry.media.item, tint: tint(for: entry.mode))
                    }
                    .buttonStyle(ShelfPressStyle())
                    .contextMenu {
                        Button(role: .destructive) {
                            withAnimation { store.removeFavorite(entry) }
                        } label: {
                            Label("Убрать из закладок", systemImage: "heart.slash")
                        }
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 4)
        }
    }

    @ViewBuilder
    private var historyContent: some View {
        if store.history.isEmpty {
            emptyState(icon: "clock", text: "Открытые главы будут сохраняться здесь.")
        } else {
            VStack(alignment: .leading, spacing: 10) {
                if let first = store.history.first {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("Продолжить чтение")
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(.white.opacity(0.55))
                        NavigationLink(value: first) {
                            HStack(spacing: 14) {
                                AsyncImage(url: first.media.banner ?? first.media.cover) { phase in
                                    if case .success(let img) = phase { img.resizable().scaledToFill() }
                                    else { Rectangle().fill(.white.opacity(0.1)) }
                                }
                                .frame(width: 78, height: 110)
                                .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                                .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(.white.opacity(0.2), lineWidth: 1))
                                VStack(alignment: .leading, spacing: 6) {
                                    Text(first.media.title)
                                        .font(.system(size: 16, weight: .bold, design: .rounded))
                                        .foregroundStyle(.white)
                                        .lineLimit(2)
                                        .multilineTextAlignment(.leading)
                                    Text("Глава \(first.number)")
                                        .font(.system(size: 12, weight: .semibold))
                                        .foregroundStyle(.white.opacity(0.65))
                                    HStack(spacing: 5) {
                                        Image(systemName: "play.fill").font(.system(size: 10, weight: .bold))
                                        Text("Продолжить").font(.system(size: 12, weight: .bold, design: .rounded))
                                    }
                                    .foregroundStyle(.white)
                                    .padding(.horizontal, 12).padding(.vertical, 7)
                                    .modifier(GlassSurface(shape: Capsule(), tint: tint(for: first.mode), opacity: 0.4))
                                }
                                Spacer()
                            }
                            .padding(12)
                            .modifier(GlassSurface(shape: RoundedRectangle(cornerRadius: 24, style: .continuous), tint: tint(for: first.mode), opacity: 0.16))
                        }
                        .buttonStyle(ShelfPressStyle())
                    }
                    .padding(.horizontal, 16)
                    .padding(.bottom, 4)
                }
                HStack {
                    Text("Недавно читал")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(.white.opacity(0.55))
                    Spacer()
                    Button("Очистить") {
                        withAnimation { store.clearHistory() }
                    }
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.75))
                }
                .padding(.horizontal, 16)

                LazyVStack(spacing: 8) {
                    ForEach(store.history) { entry in
                        NavigationLink(value: entry) {
                            HStack(spacing: 12) {
                                AsyncImage(url: entry.media.cover) { phase in
                                    if case .success(let img) = phase { img.resizable().scaledToFill() }
                                    else { Rectangle().fill(.white.opacity(0.1)) }
                                }
                                .frame(width: 52, height: 74)
                                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(entry.media.title)
                                        .font(.system(size: 14, weight: .semibold, design: .rounded))
                                        .foregroundStyle(.white)
                                        .lineLimit(2)
                                        .multilineTextAlignment(.leading)
                                    Text("Глава \(entry.number)\(entry.title.isEmpty ? "" : " · \(entry.title)")")
                                        .font(.system(size: 12, weight: .medium))
                                        .foregroundStyle(.white.opacity(0.65))
                                        .lineLimit(1)
                                    Text(timeText(entry.readAt))
                                        .font(.system(size: 11, weight: .medium))
                                        .foregroundStyle(.white.opacity(0.45))
                                }
                                Spacer()
                                Image(systemName: "chevron.right")
                                    .font(.system(size: 12, weight: .bold))
                                    .foregroundStyle(.white.opacity(0.4))
                            }
                            .padding(10)
                            .modifier(GlassSurface(shape: RoundedRectangle(cornerRadius: 20, style: .continuous), tint: .white, opacity: 0.05))
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 16)
            }
        }
    }

    private func emptyState(icon: String, text: String) -> some View {
        VStack(spacing: 12) {
            Image(systemName: icon)
                .font(.system(size: 34))
                .foregroundStyle(.white.opacity(0.4))
            Text(text)
                .font(.system(size: 14))
                .foregroundStyle(.white.opacity(0.6))
                .multilineTextAlignment(.center)
                .padding(.horizontal, 40)
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 80)
    }

    private func tint(for mode: AppMode) -> Color {
        let c = colorFromHex(mode.tint[0])
        return Color(red: c[0], green: c[1], blue: c[2])
    }

    private func timeText(_ date: Date) -> String {
        let f = RelativeDateTimeFormatter()
        f.unitsStyle = .short
        f.locale = Locale(identifier: "ru_RU")
        return f.localizedString(for: date, relativeTo: Date())
    }
}
