import Charts
import SwiftData
import SwiftUI

struct HomeDashboardView: View {
    @Environment(Router.self) private var router
    @Query private var albums: [Album]

    var body: some View {
        let inProgress = albums.filter { $0.status == .inProgress }.sorted { $0.lastActivity > $1.lastActivity }
        let completed = LibrarySort.recent.sort(albums.filter { $0.status == .completed })
        let upNext = LibrarySort.upNext.sort(albums.filter { $0.status == .agenda })

        ScrollView {
            if albums.isEmpty {
                ContentUnavailableView {
                    Label("Start Your Agenda", systemImage: "music.note.list")
                } description: {
                    Text("Find an album you've been meaning to hear, then check off tracks as you listen.")
                } actions: {
                    Button("Find Albums") { router.show(.search) }.buttonStyle(.borderedProminent)
                }
                .padding(.top, 100)
            } else {
                VStack(alignment: .leading, spacing: 32) {
                    if !inProgress.isEmpty {
                        VStack(alignment: .leading, spacing: 14) {
                            SectionHeader("Continue Listening")
                            LazyVGrid(columns: [GridItem(.adaptive(minimum: 300), spacing: 14)], spacing: 14) {
                                ForEach(inProgress.prefix(4)) { ContinueCard(album: $0) }
                            }
                        }
                    }
                    stats(completed: completed)
                    shelf("Up Next", upNext, .agenda)
                    shelf("Recently Completed", completed, .completed)
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 300), spacing: 14, alignment: .top)], spacing: 14) {
                        ListeningChart(albums: albums)
                        RatingChart(albums: completed)
                    }
                }
                .padding(Layout.margin)
            }
        }
        .navigationTitle("Home")
    }

    private func stats(completed: [Album]) -> some View {
        let tracks = albums.flatMap(\.tracks)
        let millis = tracks.reduce(0) { $0 + ($1.isListened ? $1.trackTimeMillis ?? 0 : 0) }
        let artists = Dictionary(grouping: completed, by: \.artist).mapValues(\.count)
        let topArtist = artists.max { ($0.value, $1.key) < ($1.value, $0.key) }
        let topArtistId = completed.first { $0.artist == topArtist?.key }?.artistId

        return LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: 14)], spacing: 14) {
            StatCard(title: "Completed", value: "\(completed.count)", icon: "checkmark.seal.fill", color: .green) { router.show(.library(.completed)) }
            StatCard(title: "Time Listened", value: Format.duration(millis), icon: "clock.fill", color: .orange) { router.push(.listeningTime) }
            StatCard(title: "Liked Tracks", value: "\(tracks.count { $0.isLiked })", icon: "heart.fill", color: .red) { router.push(.likedTracks) }
            StatCard(title: "Top Artist", value: topArtist?.key ?? "None yet", icon: "music.mic", color: .purple) {
                if let topArtistId, let name = topArtist?.key { router.push(.artist(id: topArtistId, name: name)) }
            }
        }
    }

    @ViewBuilder private func shelf(_ title: String, _ albums: [Album], _ status: AlbumStatus) -> some View {
        if !albums.isEmpty {
            VStack(alignment: .leading, spacing: 14) {
                SectionHeader(title: title) { Button("Show All") { router.show(.library(status)) }.buttonStyle(.borderless) }
                ScrollView(.horizontal) {
                    LazyHStack(alignment: .top, spacing: 18) {
                        ForEach(albums.prefix(12)) { album in
                            Button { router.push(.saved(album)) } label: { SavedAlbumCard(album: album).frame(width: 150) }.buttonStyle(.plain)
                        }
                    }
                }
                .scrollIndicators(.hidden)
                .scrollClipDisabled()
            }
        }
    }
}

/// An album in progress, with its next track ready to check off.
private struct ContinueCard: View {
    let album: Album
    @Environment(Library.self) private var library
    @Environment(Router.self) private var router
    @State private var showReview = false

    var body: some View {
        HStack(spacing: 14) {
            Button { router.push(.saved(album)) } label: {
                HStack(spacing: 14) {
                    ArtworkView(url: album.artworkUrlString, maxPixels: 240, keep: true).frame(width: 84)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(album.title).font(.headline).lineLimit(1)
                        Text(album.artist).font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
                        ProgressView(value: album.progress)
                        if let next = album.nextTrack { Text("Next: \(next.title)").font(.caption).foregroundStyle(.secondary).lineLimit(1) }
                    }
                }
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            if let next = album.nextTrack {
                Button {
                    withAnimation { if library.setListened(true, for: next) { showReview = true } }
                } label: {
                    Image(systemName: "checkmark.circle").font(.title2).frame(width: 40, height: 44).contentShape(.rect)
                }
                .buttonStyle(.plain)
                .foregroundStyle(.tint)
                .accessibilityLabel("Mark \(next.title) listened")
                .help("Mark “\(next.title)” listened")
            }
        }
        .padding(12)
        .panel()
        .sheet(isPresented: $showReview) { RatingSheetView(album: album) }
    }
}

struct StatCard: View {
    let title: String
    let value: String
    let icon: String
    let color: Color
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 8) {
                Image(systemName: icon).font(.title3).foregroundStyle(color)
                Text(value).font(.title2.bold()).lineLimit(1).minimumScaleFactor(0.6)
                Text(title).font(.subheadline).foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(16)
            .panel()
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
        .accessibilityValue(value)
        .accessibilityAddTraits(.isButton)
    }
}

private struct ListeningChart: View {
    let albums: [Album]

    var body: some View {
        let calendar = Calendar.current
        let thisWeek = calendar.dateInterval(of: .weekOfYear, for: .now)?.start ?? .now
        let weeks = (0..<10).reversed().compactMap { calendar.date(byAdding: .weekOfYear, value: -$0, to: thisWeek) }
        let minutes = albums.flatMap(\.tracks).reduce(into: [Date: Double]()) { totals, track in
            guard track.isListened, let date = track.listenedChangedAt, let week = calendar.dateInterval(of: .weekOfYear, for: date)?.start else { return }
            totals[week, default: 0] += Double(track.trackTimeMillis ?? 0) / 60000
        }
        let hasData = weeks.contains { minutes[$0] != nil }

        ChartCard(title: "Minutes per Week", emptyMessage: hasData ? nil : "Fills in as you check off tracks.") {
            Chart(weeks, id: \.self) { week in
                BarMark(x: .value("Week", week, unit: .weekOfYear), y: .value("Minutes", minutes[week] ?? 0))
                    .foregroundStyle(.orange.gradient)
                    .cornerRadius(4)
            }
            .chartXAxis { AxisMarks(values: .stride(by: .weekOfYear, count: 3)) { AxisValueLabel(format: .dateTime.month(.abbreviated).day()) } }
        }
    }
}

private struct RatingChart: View {
    let albums: [Album]

    var body: some View {
        let counts = Dictionary(grouping: albums.compactMap(\.rating)) { $0 }.mapValues(\.count)
        ChartCard(title: "Your Ratings", emptyMessage: counts.isEmpty ? "Rate a completed album to see the spread." : nil) {
            Chart(1...5, id: \.self) { stars in
                BarMark(x: .value("Rating", "\(stars)★"), y: .value("Albums", counts[stars] ?? 0))
                    .foregroundStyle(.yellow.gradient)
                    .cornerRadius(4)
            }
            .chartYAxis { AxisMarks(values: .automatic(desiredCount: 4)) { value in
                if let count = value.as(Double.self), count == count.rounded() { AxisGridLine(); AxisValueLabel("\(Int(count))") }
            } }
        }
    }
}

private struct ChartCard<Content: View>: View {
    let title: String
    let emptyMessage: String?
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(title).font(.headline)
            if let emptyMessage {
                Text(emptyMessage).font(.subheadline).foregroundStyle(.secondary).frame(maxWidth: .infinity, minHeight: 150)
            } else {
                content.frame(height: 150)
            }
        }
        .padding(16)
        .panel()
    }
}
