import SwiftUI

@main
struct MangaGlassApp: App {
    var body: some Scene {
        WindowGroup {
            RootView()
                .preferredColorScheme(.dark)
        }
    }
}

enum RootTab: String, CaseIterable, Identifiable {
    case anime, manga, hentai, library, account
    var id: String { rawValue }

    var title: String {
        switch self {
        case .anime: return "Аниме"
        case .manga: return "Манга"
        case .hentai: return "18+"
        case .library: return "Библиотека"
        case .account: return "Профиль"
        }
    }
    var icon: String {
        switch self {
        case .anime: return "play.tv.fill"
        case .manga: return "book.fill"
        case .hentai: return "flame.fill"
        case .library: return "books.vertical.fill"
        case .account: return "person.crop.circle.fill"
        }
    }
    var mode: AppMode? {
        switch self {
        case .anime: return .anime
        case .manga: return .manga
        case .hentai: return .hentai
        default: return nil
        }
    }
    var tint: Color {
        let hex: String
        switch self {
        case .anime: hex = "#5E5CE6"
        case .manga: hex = "#30D158"
        case .hentai: hex = "#FF375F"
        case .library: hex = "#64D2FF"
        case .account: hex = "#BF5AF2"
        }
        let c = colorFromHex(hex)
        return Color(red: c[0], green: c[1], blue: c[2])
    }
    var backgroundMode: AppMode {
        switch self {
        case .anime: return .anime
        case .manga, .library: return .manga
        case .hentai: return .hentai
        case .account: return .anime
        }
    }
}

struct RootView: View {
    @State private var tab: RootTab = .anime
    @State private var adultUnlocked = false
    @State private var pendingAdult = false
    @AppStorage("mg_adult_ok") private var adultSaved = false

    var body: some View {
        ZStack {
            AnimatedBackground(mode: tab.backgroundMode)
                .animation(.easeInOut(duration: 0.6), value: tab)

            VStack(spacing: 0) {
                TopBar(tab: tab)
                    .padding(.horizontal, 16)
                    .padding(.top, 8)
                    .padding(.bottom, 6)

                Group {
                    switch tab {
                    case .anime:
                        BrowseView(mode: .anime, key: "anime")
                    case .manga:
                        BrowseView(mode: .manga, key: "manga")
                    case .hentai:
                        BrowseView(mode: .hentai, key: "hentai")
                    case .library:
                        LibraryView(embedded: true)
                    case .account:
                        AccountView(embedded: true)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .transition(.opacity.combined(with: .scale(scale: 0.98)))
                .id(tab)
            }

            VStack {
                Spacer()
                GlassTabBar(tab: $tab) { target in
                    if target == .hentai && !adultSaved && !adultUnlocked {
                        pendingAdult = true
                    } else {
                        withAnimation(.spring(response: 0.4, dampingFraction: 0.86)) { tab = target }
                    }
                }
            }
        }
        .alert("Тебе точно 18+?", isPresented: $pendingAdult) {
            Button("Отмена", role: .cancel) {}
            Button("Мне 18+") {
                adultSaved = true
                withAnimation(.spring(response: 0.4, dampingFraction: 0.86)) { tab = .hentai }
            }
        } message: {
            Text("Режим 18+ содержит контент только для взрослых.")
        }
    }
}

struct GlassTabBar: View {
    @Binding var tab: RootTab
    var onSelect: (RootTab) -> Void
    @Namespace private var ns

    var body: some View {
        HStack(spacing: 2) {
            ForEach(RootTab.allCases) { item in
                Button {
                    onSelect(item)
                } label: {
                    VStack(spacing: 4) {
                        Image(systemName: item.icon)
                            .font(.system(size: 17, weight: .semibold))
                        Text(item.title)
                            .font(.system(size: 10, weight: .semibold, design: .rounded))
                            .lineLimit(1)
                            .minimumScaleFactor(0.7)
                    }
                    .foregroundStyle(tab == item ? .white : .white.opacity(0.62))
                    .frame(maxWidth: .infinity)
                    .frame(height: 54)
                    .background {
                        if tab == item {
                            RoundedRectangle(cornerRadius: 22, style: .continuous)
                                .fill(item.tint.opacity(0.38))
                                .matchedGeometryEffect(id: "tabsel", in: ns)
                        }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(item.title)
            }
        }
        .padding(6)
        .modifier(GlassSurface(shape: RoundedRectangle(cornerRadius: 28, style: .continuous), tint: .white, opacity: 0.1))
        .shadow(color: .black.opacity(0.35), radius: 18, y: 8)
        .padding(.horizontal, 12)
        .padding(.bottom, 4)
    }
}

struct AnimatedBackground: View {
    let mode: AppMode
    @State private var animate = false

    var body: some View {
        ZStack {
            Color(red: 0.03, green: 0.03, blue: 0.07).ignoresSafeArea()
            ForEach(Array(mode.tint.enumerated()), id: \.offset) { idx, hex in
                let c = colorFromHex(hex)
                Circle()
                    .fill(Color(red: c[0], green: c[1], blue: c[2]).opacity(0.38))
                    .frame(width: 360, height: 360)
                    .blur(radius: 90)
                    .offset(x: animate ? CGFloat(idx * 110 - 110) : CGFloat(-idx * 110 + 130), y: animate ? CGFloat(idx * 130 - 260) : CGFloat(-idx * 110 - 200))
                    .animation(.easeInOut(duration: 9).repeatForever(autoreverses: true).delay(Double(idx) * 0.6), value: animate)
            }
        }
        .ignoresSafeArea()
        .onAppear { animate = true }
    }
}

struct TopBar: View {
    let tab: RootTab

    var body: some View {
        HStack(alignment: .center) {
            VStack(alignment: .leading, spacing: 2) {
                Text("MangaGlass")
                    .font(.system(size: 30, weight: .bold, design: .rounded))
                    .foregroundStyle(.white)
                Text(subtitle)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(.white.opacity(0.6))
            }
            Spacer()
            Image(systemName: tab.icon)
                .font(.system(size: 20, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 46, height: 46)
                .modifier(GlassSurface(shape: Circle(), tint: tab.tint, opacity: 0.28))
        }
    }

    private var subtitle: String {
        switch tab {
        case .anime: return "аниме · AniList"
        case .manga: return "манга · MangaLib"
        case .hentai: return "18+ · MangaDex"
        case .library: return "закладки и история"
        case .account: return "аккаунт MangaLib"
        }
    }
}

struct GlassSurface: ViewModifier {
    let shape: AnyShape
    let tint: Color
    let opacity: Double

    init<S: Shape>(shape: S, tint: Color = .white, opacity: Double = 0.12) {
        self.shape = AnyShape(shape)
        self.tint = tint
        self.opacity = opacity
    }

    @ViewBuilder
    func body(content: Content) -> some View {
        if #available(iOS 26.0, *) {
            content.glassEffect(.regular.tint(tint.opacity(opacity)), in: shape)
        } else {
            content
                .background(.ultraThinMaterial, in: shape)
                .overlay(shape.stroke(Color.white.opacity(0.16), lineWidth: 1))
        }
    }
}

struct ShelfCard: View {
    let item: MediaItem
    let tint: Color

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ZStack(alignment: .bottomLeading) {
                AsyncImage(url: item.cover) { phase in
                    switch phase {
                    case .success(let img): img.resizable().scaledToFill()
                    case .failure: placeholder
                    case .empty: placeholder.overlay(ProgressView().tint(.white))
                    @unknown default: placeholder
                    }
                }
                .frame(height: 230)
                .frame(maxWidth: .infinity)
                .clipped()
                LinearGradient(colors: [.clear, .black.opacity(0.7)], startPoint: .center, endPoint: .bottom)
                if let score = item.score {
                    Text("★ \(score)")
                        .font(.system(size: 12, weight: .bold))
                        .padding(.horizontal, 8).padding(.vertical, 4)
                        .background(.ultraThinMaterial, in: Capsule())
                        .padding(8)
                        .frame(maxWidth: .infinity, alignment: .trailing)
                        .frame(maxHeight: .infinity, alignment: .top)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).strokeBorder(tint.opacity(0.35), lineWidth: 1))
            Text(item.title)
                .font(.system(size: 14, weight: .semibold, design: .rounded))
                .foregroundStyle(.white)
                .lineLimit(2)
                .multilineTextAlignment(.leading)
            if !item.subtitle.isEmpty {
                Text(item.subtitle)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.white.opacity(0.55))
                    .lineLimit(1)
            }
        }
    }

    private var placeholder: some View {
        ZStack {
            Rectangle().fill(.white.opacity(0.08))
            Image(systemName: "sparkles")
                .font(.system(size: 28))
                .foregroundStyle(.white.opacity(0.3))
        }
    }
}
