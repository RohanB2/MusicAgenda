import SwiftUI

// MARK: - Formatting

enum Format {
    static func trackLength(_ millis: Int?) -> String {
        guard let millis, millis > 0 else { return "" }
        let seconds = millis / 1000
        if seconds >= 3600 { return String(format: "%d:%02d:%02d", seconds / 3600, seconds / 60 % 60, seconds % 60) }
        return String(format: "%d:%02d", seconds / 60, seconds % 60)
    }

    static func duration(_ millis: Int) -> String {
        let minutes = millis / 60000
        if minutes < 60 { return "\(minutes) min" }
        return minutes % 60 == 0 ? "\(minutes / 60) hr" : "\(minutes / 60) hr \(minutes % 60) min"
    }

    /// Release dates arrive as full timestamps or as plain days, always meaning a calendar day.
    static func releaseDate(_ string: String?) -> Date? {
        guard let day = string?.prefix(10) else { return nil }
        return try? Date(String(day), strategy: .iso8601.year().month().day())
    }

    static func year(_ string: String?) -> String? {
        guard let string, string.count >= 4 else { return nil }
        return String(string.prefix(4))
    }

    static func longDate(_ string: String?) -> String? {
        var style = Date.FormatStyle(date: .long, time: .omitted)
        style.timeZone = .gmt
        return releaseDate(string)?.formatted(style)
    }
}

// MARK: - Artwork

struct ArtworkView: View {
    let url: String?
    var size = ArtworkSize.large
    /// Downsampled size in memory; keep it near the size on screen.
    var maxPixels = 600
    var cornerRadius: CGFloat = 10
    /// True for library albums, whose covers are kept on disk.
    var keep = false

    @State private var image: CGImage?
    @State private var failed = false

    var body: some View {
        Color.secondary.opacity(0.15)
            .overlay {
                if let image {
                    Image(decorative: image, scale: 1).resizable().scaledToFill().transition(.opacity)
                } else if failed || url == nil {
                    Image(systemName: "music.note").font(.title2).foregroundStyle(.secondary)
                }
            }
            .aspectRatio(1, contentMode: .fit)
            .clipShape(.rect(cornerRadius: cornerRadius))
            .task(id: url) {
                failed = false
                guard let link = ArtworkCache.url(url, size: size) else { image = nil; return }
                let loaded = await ArtworkCache.shared.image(for: link, maxPixels: maxPixels, keep: keep)
                guard !Task.isCancelled else { return }
                withAnimation(.easeOut(duration: 0.2)) { image = loaded; failed = loaded == nil }
            }
            .accessibilityHidden(true)
    }
}

/// The album cover, blurred to fill the window.
struct BlurredBackdrop: View {
    let url: String?
    var keep = false
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        GeometryReader { geometry in
            ArtworkView(url: url, size: ArtworkSize.small, maxPixels: 100, cornerRadius: 0, keep: keep)
                .scaledToFill()
                .frame(width: geometry.size.width, height: geometry.size.height)
                .blur(radius: 80, opaque: true)
                // Averaging a cover greys it out; put the colour back.
                .saturation(1.8)
                .opacity(colorScheme == .dark ? 0.55 : 0.32)
        }
        .background(Color.page)
        .ignoresSafeArea()
        .accessibilityHidden(true)
    }
}

// MARK: - Small pieces

struct ExplicitBadge: View {
    var body: some View {
        Image(systemName: "e.square.fill").font(.caption).foregroundStyle(.secondary).accessibilityLabel("Explicit")
    }
}

struct StarRating: View {
    let rating: Int?
    var font: Font = .title3
    /// Nil makes the stars display only.
    var onChange: ((Int?) -> Void)?

    var body: some View {
        if let onChange {
            HStack(spacing: 4) {
                ForEach(1...5, id: \.self) { star in
                    Button {
                        // Tapping the current rating clears it.
                        withAnimation(.spring(response: 0.3, dampingFraction: 0.6)) { onChange(star == rating ? nil : star) }
                    } label: {
                        icon(star).contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                }
            }
            .sensoryFeedback(.selection, trigger: rating)
            .accessibilityElement()
            .accessibilityLabel("Rating")
            .accessibilityValue(label)
            .accessibilityAdjustableAction { direction in
                let current = rating ?? 0
                let next = direction == .increment ? min(current + 1, 5) : max(current - 1, 0)
                onChange(next == 0 ? nil : next)
            }
        } else {
            HStack(spacing: 2) { ForEach(1...5, id: \.self) { icon($0) } }
                .accessibilityElement()
                .accessibilityLabel(label)
        }
    }

    private var label: String { rating.map { "\($0) of 5 stars" } ?? "Not rated" }

    private func icon(_ star: Int) -> some View {
        let filled = star <= (rating ?? 0)
        return Image(systemName: filled ? "star.fill" : "star").font(font).foregroundStyle(.yellow.opacity(filled ? 1 : 0.45))
    }
}

struct SectionHeader<Trailing: View>: View {
    let title: String
    @ViewBuilder var trailing: Trailing

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            Text(title).font(.title2.bold()).accessibilityAddTraits(.isHeader)
            Spacer()
            trailing
        }
    }
}

extension SectionHeader where Trailing == EmptyView {
    init(_ title: String) { self.init(title: title) { EmptyView() } }
}

struct CatalogErrorView: View {
    let error: CatalogError
    let retry: () -> Void

    var body: some View {
        ContentUnavailableView {
            Label(error.title, systemImage: error.icon)
        } description: {
            Text(error.errorDescription ?? "")
        } actions: {
            Button("Try Again", action: retry).buttonStyle(.bordered)
        }
    }
}

extension View {
    /// Lifts a card under the pointer. Does nothing on iPhone.
    func hoverLift() -> some View { modifier(HoverLift()) }

    /// The translucent panel used for track lists and dashboard cards.
    func panel(cornerRadius: CGFloat = 18) -> some View {
        background(.ultraThinMaterial, in: .rect(cornerRadius: cornerRadius))
    }
}

private struct HoverLift: ViewModifier {
    @State private var isHovering = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content
            .scaleEffect(isHovering && !reduceMotion ? 1.02 : 1)
            .shadow(color: .black.opacity(isHovering ? 0.25 : 0), radius: 10, y: 5)
            .animation(.spring(response: 0.3, dampingFraction: 0.7), value: isHovering)
            .onHover { isHovering = $0 }
    }
}

extension Color {
    /// The solid colour behind a page.
    static var page: Color {
        #if os(macOS)
        Color(nsColor: .windowBackgroundColor)
        #else
        Color(uiColor: .systemBackground)
        #endif
    }
}

// MARK: - Layout

enum Layout {
    #if os(macOS)
    static let margin: CGFloat = 32
    static let cardMinimum: CGFloat = 160
    #else
    static let margin: CGFloat = 16
    static let cardMinimum: CGFloat = 150
    #endif
    static let cardColumns = [GridItem(.adaptive(minimum: cardMinimum, maximum: 220), spacing: 18, alignment: .top)]
}

// MARK: - Apple Music

enum AppleMusic {
    static func url(album: String, track: String? = nil) -> URL? {
        #if os(macOS)
        let scheme = "music" // Opens the Music app rather than the browser.
        #else
        let scheme = "https"
        #endif
        return URL(string: "\(scheme)://music.apple.com/album/id\(album)" + (track.map { "?i=\($0)" } ?? ""))
    }
}
