import SwiftUI

struct BrowseView: View {
    let mode: AppMode
    let key: String
    @State private var items: [MediaItem] = []
    @State private var query = ""
    @State private var loading = true
    @State private var loadingMore = false
    @State private var page = 1
    @State private var hasMore = true
    @State private var errorText: String?

    private var tint: Color {
        let c = colorFromHex(mode.tint[0])
        return Color(red: c[0], green: c[1], blue: c[2])
    }
    private let columns = [GridItem(.flexible(), spacing: 14), GridItem(.flexible(), spacing: 14)]

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    HStack(spacing: 10) {
                        Image(systemName: "magnifyingglass")
                            .foregroundStyle(.white.opacity(0.6))
                        TextField("", text: $query, prompt: Text(mode == .anime ? "Найти аниме" : "Найти мангу").foregroundStyle(.white.opacity(0.4)))
                            .foregroundStyle(.white)
                            .submitLabel(.search)
                            .onSubmit { Task { await load() } }
                            .autocorrectionDisabled()
                        if !query.isEmpty {
                            Button { query = ""; Task { await load() } } label: {
                                Image(systemName: "xmark.circle.fill").foregroundStyle(.white.opacity(0.5))
                            }
                        }
                    }
                    .padding(.horizontal, 16)
                    .frame(height: 48)
                    .modifier(GlassSurface(shape: Capsule(), tint: tint, opacity: 0.14))

                    if loading {
                        LazyVGrid(columns: columns, spacing: 18) {
                            ForEach(0..<6, id: \.self) { _ in
                                RoundedRectangle(cornerRadius: 22, style: .continuous)
                                    .fill(.white.opacity(0.07))
                                    .frame(height: 260)
                            }
                        }
                        .padding(.top, 4)
                    } else if let errorText {
                        VStack(spacing: 12) {
                            Image(systemName: "wifi.exclamationmark").font(.system(size: 32)).foregroundStyle(.white.opacity(0.6))
                            Text(errorText).font(.system(size: 14)).foregroundStyle(.white.opacity(0.7)).multilineTextAlignment(.center)
                            Button("Повторить") { Task { await load() } }
                                .padding(.horizontal, 22).frame(height: 42)
                                .modifier(GlassSurface(shape: Capsule(), tint: tint, opacity: 0.3))
                        }
                        .frame(maxWidth: .infinity).padding(.top, 70)
                    } else if items.isEmpty {
                        Text("Ничего не нашлось")
                            .foregroundStyle(.white.opacity(0.6))
                            .frame(maxWidth: .infinity).padding(.top, 70)
                    } else {
                        LazyVGrid(columns: columns, spacing: 18) {
                            ForEach(items) { item in
                                NavigationLink(value: item) {
                                    ShelfCard(item: item, tint: tint)
                                }
                                .buttonStyle(ShelfPressStyle())
                                .onAppear {
                                    if item.id == items.last?.id { Task { await loadMore() } }
                                }
                            }
                        }
                        .padding(.top, 4)
                        if loadingMore {
                            ProgressView().tint(.white).padding(.top, 14)
                        }
                    }
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 110)
            }
            .scrollIndicators(.hidden)
            .navigationDestination(for: MediaItem.self) { item in
                DetailView(item: item, mode: mode)
            }
        }
        .task(id: key) { await load() }
    }

    private func load() async {
        loading = true
        errorText = nil
        page = 1
        hasMore = true
        do {
            let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
            if mode == .anime {
                items = try await AniListAPI.shared.search(query: q)
                hasMore = false
            } else if mode == .manga {
                items = try await MangaLibAPI.shared.search(mode: .manga, query: q, page: 1)
            } else {
                items = try await MangaDexAPI.shared.search(mode: mode, query: q)
                hasMore = false
            }
        } catch {
            errorText = "Не получилось загрузить список. Проверь интернет и попробуй ещё раз."
        }
        loading = false
    }

    private func loadMore() async {
        guard mode == .manga, hasMore, !loadingMore, !loading else { return }
        loadingMore = true
        let next = page + 1
        do {
            let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
            let more = try await MangaLibAPI.shared.search(mode: .manga, query: q, page: next)
            if more.isEmpty {
                hasMore = false
            } else {
                page = next
                let existing = Set(items.map { $0.id })
                items.append(contentsOf: more.filter { !existing.contains($0.id) })
            }
        } catch {
            hasMore = false
        }
        loadingMore = false
    }
}

struct DetailView: View {
    let item: MediaItem
    let mode: AppMode
    @State private var chapters: [ChapterItem] = []
    @State private var loadingChapters = false
    @State private var chaptersError: String?
    @State private var fullItem: MediaItem?
    @ObservedObject private var store = LibraryStore.shared

    private var tint: Color {
        let c = colorFromHex(mode.tint[0])
        return Color(red: c[0], green: c[1], blue: c[2])
    }
    private var shown: MediaItem { fullItem ?? item }
    private var readSet: Set<String> { store.readIds(mediaId: shown.id, mode: mode) }
    private var continueRoute: ChapterRoute? {
        if let last = store.lastRead(mediaId: shown.id, mode: mode) {
            return ChapterRoute(chapter: ChapterItem(id: last.chapterId, number: last.number, title: last.title, group: last.group, pages: last.pages, language: last.language, volume: last.volume, branchId: last.branchId), manga: shown, mode: mode)
        }
        if let first = chapters.first {
            return ChapterRoute(chapter: first, manga: shown, mode: mode)
        }
        return nil
    }

    var body: some View {
        ZStack {
            AnimatedBackground(mode: mode)
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    ZStack(alignment: .bottomLeading) {
                        AsyncImage(url: shown.banner ?? shown.cover) { phase in
                            if case .success(let img) = phase { img.resizable().scaledToFill() }
                            else { Rectangle().fill(.white.opacity(0.08)) }
                        }
                        .frame(height: 240).frame(maxWidth: .infinity).clipped()
                        LinearGradient(colors: [.clear, Color(red: 0.03, green: 0.03, blue: 0.07)], startPoint: .top, endPoint: .bottom)
                        HStack(alignment: .bottom, spacing: 14) {
                            AsyncImage(url: shown.cover) { phase in
                                if case .success(let img) = phase { img.resizable().scaledToFill() }
                                else { Rectangle().fill(.white.opacity(0.1)) }
                            }
                            .frame(width: 96, height: 138)
                            .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(.white.opacity(0.25), lineWidth: 1))
                            VStack(alignment: .leading, spacing: 6) {
                                Text(shown.title)
                                    .font(.system(size: 23, weight: .bold, design: .rounded))
                                    .foregroundStyle(.white)
                                if !shown.subtitle.isEmpty {
                                    Text(shown.subtitle).font(.system(size: 12, weight: .medium)).foregroundStyle(.white.opacity(0.65))
                                }
                                if !shown.extra.isEmpty {
                                    Text(shown.extra).font(.system(size: 12, weight: .semibold)).foregroundStyle(tint)
                                }
                            }
                        }
                        .padding(.horizontal, 16).padding(.bottom, 12)
                    }
                    .frame(height: 240)
                    .clipShape(RoundedRectangle(cornerRadius: 26, style: .continuous))
                    .padding(.horizontal, 12)

                    if !shown.genres.isEmpty {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 8) {
                                ForEach(shown.genres, id: \.self) { g in
                                    Text(g)
                                        .font(.system(size: 12, weight: .semibold))
                                        .foregroundStyle(.white.opacity(0.85))
                                        .padding(.horizontal, 12).padding(.vertical, 7)
                                        .modifier(GlassSurface(shape: Capsule(), tint: tint, opacity: 0.22))
                                }
                            }
                            .padding(.horizontal, 16)
                        }
                    }

                    if !shown.synopsis.isEmpty {
                        VStack(alignment: .leading, spacing: 8) {
                            Text("Описание").font(.system(size: 17, weight: .bold, design: .rounded)).foregroundStyle(.white)
                            Text(shown.synopsis)
                                .font(.system(size: 14))
                                .foregroundStyle(.white.opacity(0.78))
                                .lineSpacing(4)
                        }
                        .padding(16)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .modifier(GlassSurface(shape: RoundedRectangle(cornerRadius: 24, style: .continuous), tint: .white, opacity: 0.06))
                        .padding(.horizontal, 16)
                    }

                    if mode == .anime {
                        if let link = shown.link {
                            Link(destination: link) {
                                HStack {
                                    Image(systemName: "play.fill")
                                    Text("Открыть на AniList")
                                        .font(.system(size: 15, weight: .bold, design: .rounded))
                                }
                                .foregroundStyle(.white)
                                .frame(maxWidth: .infinity).frame(height: 52)
                                .modifier(GlassSurface(shape: Capsule(), tint: tint, opacity: 0.34))
                            }
                            .padding(.horizontal, 16)
                        }
                    } else {
                        chaptersSection
                    }
                }
                .padding(.top, 8)
                .padding(.bottom, 110)
            }
            .scrollIndicators(.hidden)
        }
        .navigationTitle("")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    withAnimation(.spring(response: 0.3, dampingFraction: 0.7)) {
                        store.toggleFavorite(shown, mode: mode)
                    }
                } label: {
                    Image(systemName: store.isFavorite(shown, mode: mode) ? "heart.fill" : "heart")
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(store.isFavorite(shown, mode: mode) ? .pink : .white)
                }
                .accessibilityLabel(store.isFavorite(shown, mode: mode) ? "Убрать из закладок" : "В закладки")
            }
        }
        .task {
            if item.isAnime, let id = Int(item.id) {
                fullItem = try? await AniListAPI.shared.details(id: id)
            } else {
                if mode == .manga, let d = try? await MangaLibAPI.shared.details(slug: item.id, mode: .manga) {
                    fullItem = d
                }
                await loadChapters()
            }
        }
    }

    private var chaptersSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Главы").font(.system(size: 19, weight: .bold, design: .rounded)).foregroundStyle(.white)
                Spacer()
                if loadingChapters { ProgressView().tint(.white) }
            }
            .padding(.horizontal, 16)

            if let route = continueRoute, !loadingChapters {
                let isResume = store.lastRead(mediaId: shown.id, mode: mode) != nil
                NavigationLink(value: route) {
                    HStack(spacing: 8) {
                        Image(systemName: isResume ? "play.fill" : "book.fill")
                            .font(.system(size: 13, weight: .bold))
                        Text(isResume ? "Продолжить: глава \(route.chapter.number)" : "Начать с главы \(route.chapter.number)")
                            .font(.system(size: 15, weight: .bold, design: .rounded))
                    }
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity).frame(height: 50)
                    .modifier(GlassSurface(shape: Capsule(), tint: tint, opacity: 0.36))
                }
                .buttonStyle(ShelfPressStyle())
                .padding(.horizontal, 16)
            }

            if let chaptersError {
                Text(chaptersError)
                    .font(.system(size: 14)).foregroundStyle(.white.opacity(0.65))
                    .padding(.horizontal, 16)
                Button("Повторить") { Task { await loadChapters() } }
                    .padding(.horizontal, 20).frame(height: 40)
                    .modifier(GlassSurface(shape: Capsule(), tint: tint, opacity: 0.3))
                    .padding(.horizontal, 16)
            } else if !loadingChapters && chapters.isEmpty {
                Text("Глав пока нет")
                    .font(.system(size: 14)).foregroundStyle(.white.opacity(0.65))
                    .padding(.horizontal, 16)
            } else {
                LazyVStack(spacing: 8) {
                    ForEach(chapters) { ch in
                        NavigationLink(value: ChapterRoute(chapter: ch, manga: shown, mode: mode)) {
                            HStack(spacing: 12) {
                                ZStack {
                                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                                        .fill(tint.opacity(0.25))
                                        .frame(width: 48, height: 48)
                                    Text(ch.number.isEmpty ? "?" : ch.number)
                                        .font(.system(size: 14, weight: .bold, design: .rounded))
                                        .foregroundStyle(.white)
                                        .lineLimit(1).minimumScaleFactor(0.6)
                                }
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(ch.title.isEmpty ? "Глава \(ch.number)" : ch.title)
                                        .font(.system(size: 14, weight: .semibold))
                                        .foregroundStyle(readSet.contains(ch.id) ? .white.opacity(0.55) : .white)
                                        .lineLimit(1)
                                    Text(ch.pages > 0 ? "\(ch.pages) стр. · \(ch.language.uppercased())\(ch.group.isEmpty ? "" : " · \(ch.group)")" : (ch.group.isEmpty ? "Глава \(ch.number)" : ch.group))
                                        .font(.system(size: 11, weight: .medium))
                                        .foregroundStyle(.white.opacity(0.55))
                                        .lineLimit(1)
                                }
                                Spacer()
                                if readSet.contains(ch.id) {
                                    Image(systemName: "checkmark.circle.fill")
                                        .font(.system(size: 17, weight: .semibold))
                                        .foregroundStyle(tint)
                                } else {
                                    Image(systemName: "chevron.right").font(.system(size: 12, weight: .bold)).foregroundStyle(.white.opacity(0.4))
                                }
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
        .navigationDestination(for: ChapterRoute.self) { route in
            ReaderView(route: route)
        }
    }

    private func loadChapters() async {
        loadingChapters = true
        chaptersError = nil
        do {
            if mode == .manga {
                chapters = try await MangaLibAPI.shared.chapters(slug: item.id, mode: .manga)
            } else {
                chapters = try await MangaDexAPI.shared.chapters(mangaId: item.id, hentai: mode == .hentai)
            }
        } catch {
            chaptersError = "Не получилось загрузить главы."
        }
        loadingChapters = false
    }
}

struct ShelfPressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.96 : 1)
            .opacity(configuration.isPressed ? 0.9 : 1)
            .animation(.spring(response: 0.3, dampingFraction: 0.8), value: configuration.isPressed)
    }
}

struct ChapterRoute: Hashable {
    let chapter: ChapterItem
    let manga: MediaItem
    let mode: AppMode
}

struct ReaderView: View {
    let route: ChapterRoute
    @State private var pages: [URL] = []
    @State private var loading = true
    @State private var errorText: String?
    @State private var pageIndex = 0

    private var tint: Color {
        let c = colorFromHex(route.mode.tint[0])
        return Color(red: c[0], green: c[1], blue: c[2])
    }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            if loading {
                ProgressView("Загружаю страницы...").tint(.white).foregroundStyle(.white.opacity(0.7))
            } else if let errorText {
                VStack(spacing: 12) {
                    Text(errorText).foregroundStyle(.white.opacity(0.7))
                    Button("Повторить") { Task { await load() } }
                        .padding(.horizontal, 22).frame(height: 42)
                        .modifier(GlassSurface(shape: Capsule(), tint: tint, opacity: 0.3))
                }
            } else {
                ScrollView(.vertical, showsIndicators: false) {
                    LazyVStack(spacing: 8) {
                        ForEach(Array(pages.enumerated()), id: \.offset) { idx, url in
                            AsyncImage(url: url) { phase in
                                switch phase {
                                case .success(let img): img.resizable().scaledToFit()
                                case .failure: Color.white.opacity(0.1).frame(height: 400)
                                case .empty: ProgressView().tint(.white).frame(height: 400)
                                @unknown default: EmptyView()
                                }
                            }
                            .frame(maxWidth: .infinity)
                            .id(idx)
                        }
                    }
                    .padding(.top, 8)
                    .padding(.bottom, 96)
                }
                .ignoresSafeArea(edges: .bottom)
                VStack {
                    HStack {
                        Text("Глава \(route.chapter.number)")
                            .font(.system(size: 13, weight: .bold, design: .rounded))
                            .foregroundStyle(.white)
                        Spacer()
                        Text("\(pages.count) стр.")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(.white.opacity(0.7))
                    }
                    .padding(.horizontal, 14).frame(height: 40)
                    .modifier(GlassSurface(shape: Capsule(), tint: .white, opacity: 0.1))
                    .padding(.horizontal, 16)
                    Spacer()
                }
                .padding(.top, 4)
            }
        }
        .navigationTitle(route.manga.title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(.hidden, for: .navigationBar)
        .task { await load() }
    }

    private func load() async {
        loading = true
        errorText = nil
        do {
            if route.mode == .manga {
                pages = try await MangaLibAPI.shared.pages(slug: route.manga.id, volume: route.chapter.volume, number: route.chapter.number, branchId: route.chapter.branchId, mode: .manga)
            } else {
                pages = try await MangaDexAPI.shared.pages(chapterId: route.chapter.id)
                if pages.isEmpty {
                    pages = try await MangaDexAPI.shared.pages(chapterId: route.chapter.id, saver: true)
                }
            }
            if pages.isEmpty { errorText = "Страницы не загрузились." }
            else { LibraryStore.shared.record(route: route, pages: pages.count) }
        } catch {
            errorText = error.localizedDescription
        }
        loading = false
    }
}
