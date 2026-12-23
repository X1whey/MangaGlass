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

struct RootView: View {
    @State private var mode: AppMode = .anime
    @State private var adultUnlocked = false
    @State private var pendingAdult = false
    @AppStorage("mg_adult_ok") private var adultSaved = false

    var body: some View {
        ZStack {
            AnimatedBackground(mode: mode)
            VStack(spacing: 0) {
                TopBar(mode: $mode) { target in
                    if target == .hentai && !adultSaved && !adultUnlocked {
                        pendingAdult = true
                    } else {
                        withAnimation(.spring(response: 0.45, dampingFraction: 0.85)) { mode = target }
                    }
                }
                .padding(.horizontal, 16)
                .padding(.top, 8)
                .padding(.bottom, 6)

                Group {
                    switch mode {
                    case .anime:
                        BrowseView(mode: .anime, key: "anime")
                    case .manga:
                        BrowseView(mode: .manga, key: "manga")
                    case .hentai:
                        BrowseView(mode: .hentai, key: "hentai")
                    }
                }
                .transition(.opacity.combined(with: .scale(scale: 0.98)))
                .id(mode)
            }
        }
        .alert("Тебе точно 18+?", isPresented: $pendingAdult) {
            Button("Отмена", role: .cancel) {}
            Button("Мне 18+") {
                adultSaved = true
                withAnimation(.spring(response: 0.45, dampingFraction: 0.85)) { mode = .hentai }
            }
        } message: {
            Text("Режим 18+ содержит контент только для взрослых.")
        }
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
    @Binding var mode: AppMode
    var onSelect: (AppMode) -> Void
    @State private var showAccount = false
    @State private var showLibrary = false
    @ObservedObject private var session = MangaLibSession.shared

    var body: some View {
        VStack(spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("MangaGlass")
                        .font(.system(size: 30, weight: .bold, design: .rounded))
                        .foregroundStyle(.white)
                    Text(subtitle)
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(.white.opacity(0.6))
                }
                Spacer()
                HStack(spacing: 8) {
                    Button { showLibrary = true } label: {
                        Image(systemName: "books.vertical.fill")
                            .font(.system(size: 20, weight: .semibold))
                            .foregroundStyle(.white)
                            .frame(width: 48, height: 48)
                            .modifier(GlassSurface(shape: Circle(), tint: tintColor, opacity: 0.2))
                    }
                    .buttonStyle(.plain)
                    Button { showAccount = true } label: {
                        Image(systemName: session.isLoggedIn ? "person.crop.circle.fill" : "person.crop.circle")
                            .font(.system(size: 22, weight: .semibold))
                            .foregroundStyle(session.isLoggedIn ? Color.green : .white)
                            .frame(width: 48, height: 48)
                            .modifier(GlassSurface(shape: Circle(), tint: session.isLoggedIn ? .green : .white, opacity: 0.2))
                    }
                    .buttonStyle(.plain)
                    Image(systemName: mode.icon)
                        .font(.system(size: 22, weight: .semibold))
                        .foregroundStyle(.white)
                        .frame(width: 48, height: 48)
                        .modifier(GlassSurface(shape: Circle(), tint: tintColor, opacity: 0.28))
                }
            }
            HStack(spacing: 8) {
                ForEach(AppMode.allCases) { m in
                    Button {
                        onSelect(m)
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: m.icon)
                                .font(.system(size: 13, weight: .semibold))
                            Text(m.title)
                                .font(.system(size: 14, weight: .semibold, design: .rounded))
                        }
                        .foregroundStyle(mode == m ? .white : .white.opacity(0.65))
                        .frame(maxWidth: .infinity)
                        .frame(height: 42)
                        .modifier(GlassSurface(shape: Capsule(), tint: m == mode ? tintColor(m) : .white, opacity: m == mode ? 0.3 : 0.08))
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .fullScreenCover(isPresented: $showAccount) { AccountView() }
        .fullScreenCover(isPresented: $showLibrary) { LibraryView() }
    }

    private var subtitle: String {
        switch mode {
        case .anime: return "аниме · AniList"
        case .manga: return "манга · MangaLib"
        case .hentai: return "18+ · MangaDex"
        }
    }
    private var tintColor: Color { tintColor(mode) }
    private func tintColor(_ m: AppMode) -> Color {
        let c = colorFromHex(m.tint[0])
        return Color(red: c[0], green: c[1], blue: c[2])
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
