//
//  SearchAlbumDetailView.swift
//  MusicAgenda
//
//  Created by Rohan Batra on 6/15/26.
//

import SwiftUI
import SwiftData

struct SearchAlbumDetailView: View {
    @Environment(\.modelContext) private var modelContext
    
    let result: ITunesResult
    var onArtistSelect: ((Int, String) -> Void)?
    @State private var tracks: [ITunesResult] = []
    @State private var isLoading = true
    @State private var isAdded = false
    
    // Check if album is already in our database
    @Query private var savedAlbums: [Album]

    var body: some View {
        ZStack {
            // 1. Premium Blurred Background
            GeometryReader { geometry in
                AsyncImage(url: ITunesAPI.shared.highResArtworkUrl(from: result.artworkUrl100)) { image in
                    image
                        .resizable()
                        .aspectRatio(contentMode: .fill)
                        .frame(width: geometry.size.width, height: geometry.size.height)
                        .blur(radius: 80)
                        .opacity(0.6)
                } placeholder: {
                    Color.clear
                }
            }
            .ignoresSafeArea()
            
            // 2. Main Content
            ScrollView {
                VStack(spacing: 30) {
                    // Header
                    HStack(alignment: .bottom, spacing: 30) {
                        AsyncImage(url: ITunesAPI.shared.highResArtworkUrl(from: result.artworkUrl100)) { image in
                            image.resizable().aspectRatio(contentMode: .fit)
                        } placeholder: {
                            Rectangle().fill(Color.secondary.opacity(0.2))
                        }
                        .frame(width: 240, height: 240)
                        .cornerRadius(16)
                        .shadow(color: .black.opacity(0.4), radius: 20, y: 10)
                        
                        VStack(alignment: .leading, spacing: 8) {
                            HStack(alignment: .top) {
                                Text(result.collectionName ?? "Unknown Album")
                                    .font(.system(size: 40, weight: .heavy))
                                if result.collectionExplicitness == "explicit" {
                                    Image(systemName: "e.square.fill")
                                        .foregroundStyle(.secondary)
                                        .padding(.top, 12)
                                }
                            }
                            
                            HStack(alignment: .firstTextBaseline) {
                                if let artistId = result.artistId, let artistName = result.artistName {
                                    Button {
                                        onArtistSelect?(artistId, artistName)
                                    } label: {
                                        Text(artistName)
                                            .font(.system(size: 24, weight: .semibold))
                                            .foregroundStyle(.secondary)
                                    }
                                    .buttonStyle(.plain)
                                } else {
                                    Text(result.artistName ?? "Unknown Artist")
                                        .font(.system(size: 24, weight: .semibold))
                                        .foregroundStyle(.secondary)
                                }
                                
                                Text(formattedYear)
                                    .font(.title3)
                                    .foregroundStyle(.secondary.opacity(0.8))
                            }
                            
                            if !totalDurationString.isEmpty {
                                Text(totalDurationString)
                                    .font(.subheadline)
                                    .foregroundStyle(.secondary)
                                    .padding(.top, 2)
                            }
                            
                            Button(action: addToAgenda) {
                                Label(isAdded ? "Added to Agenda" : "Add to Agenda", systemImage: isAdded ? "checkmark" : "plus")
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 5)
                                    .font(.subheadline.bold())
                            }
                            .buttonStyle(.borderedProminent)
                            .disabled(isAdded)
                            .padding(.top, 10)
                        }
                        Spacer()
                    }
                    .padding(.horizontal, 40)
                    .padding(.top, 40)
                    
                    // 3. Frosted Glass Tracklist
                    if isLoading {
                        ProgressView()
                            .padding(.top, 50)
                    } else {
                        VStack(alignment: .leading, spacing: 0) {
                            Text("Tracklist")
                                .font(.title2.bold())
                                .padding()
                            
                            Divider()
                            
                            let groupedTracks = Dictionary(grouping: tracks, by: { $0.discNumber ?? 1 })
                            let sortedDiscs = groupedTracks.keys.sorted()
                            
                            ForEach(sortedDiscs, id: \.self) { disc in
                                if sortedDiscs.count > 1 {
                                    Text("Disc \(disc)")
                                        .font(.headline)
                                        .padding(.horizontal, 20)
                                        .padding(.vertical, 10)
                                        .foregroundStyle(.secondary)
                                }
                                
                                let discTracks = groupedTracks[disc] ?? []
                                ForEach(discTracks, id: \.trackId) { track in
                                    HStack {
                                        Text("\(track.trackNumber ?? 0)")
                                            .frame(width: 30, alignment: .trailing)
                                            .foregroundStyle(.secondary)
                                        
                                        Text(track.trackName ?? "Unknown Track")
                                            .font(.system(size: 16, weight: .medium))
                                            
                                        if track.trackExplicitness == "explicit" {
                                            Image(systemName: "e.square.fill")
                                                .foregroundStyle(.secondary)
                                                .font(.caption)
                                        }
                                        Spacer()
                                        
                                        Button {
                                            if let albumId = result.collectionId, let trackId = track.trackId, let url = URL(string: "music://music.apple.com/album/id\(albumId)?i=\(trackId)") {
                                                NSWorkspace.shared.open(url)
                                            }
                                        } label: {
                                            Image(systemName: "play.fill")
                                                .font(.caption)
                                                .foregroundStyle(.secondary)
                                        }
                                        .buttonStyle(.plain)
                                        .padding(.trailing, 8)
                                        
                                        Text(formattedTrackLength(millis: track.trackTimeMillis))
                                            .font(.subheadline.monospacedDigit())
                                            .foregroundStyle(.secondary)
                                            .padding(.trailing, 10)
                                    }
                                    .padding(.vertical, 12)
                                    .padding(.horizontal, 20)
                                    
                                    if track.trackId != discTracks.last?.trackId {
                                        Divider().padding(.leading, 60)
                                    }
                                }
                                if disc != sortedDiscs.last {
                                    Divider()
                                }
                            }
                            
                            if let exactDate = formattedExactDate {
                                Text(exactDate)
                                    .font(.subheadline)
                                    .foregroundStyle(.secondary)
                                    .padding(.top, 20)
                                    .padding(.bottom, 40)
                                    .padding(.horizontal, 20)
                            }
                        }
                        .background(.ultraThinMaterial)
                        .cornerRadius(20)
                        .shadow(color: .black.opacity(0.1), radius: 10, y: 5)
                        .padding(.horizontal, 40)
                        .padding(.bottom, 40)
                    }
                }
            }
        }
        .task {
            await loadTracks()
            checkIfAlreadyAdded()
        }
    }
    
    private func loadTracks() async {
        guard let albumId = result.collectionId else { return }
        do {
            let fetched = try await ITunesAPI.shared.fetchTracks(forAlbumId: albumId)
            await MainActor.run {
                self.tracks = fetched.sorted {
                    let d1 = $0.discNumber ?? 1
                    let d2 = $1.discNumber ?? 1
                    if d1 != d2 { return d1 < d2 }
                    return ($0.trackNumber ?? 0) < ($1.trackNumber ?? 0)
                }
                self.isLoading = false
            }
        } catch {
            print("Failed to load tracks: \(error)")
        }
    }
    
    private func checkIfAlreadyAdded() {
        if let id = result.collectionId {
            isAdded = savedAlbums.contains { $0.id == String(id) }
        }
    }
    
    private func addToAgenda() {
        guard let albumId = result.collectionId else { return }
        
        let totalMillis = tracks.compactMap { $0.trackTimeMillis }.reduce(0, +)
        
        let newAlbum = Album(
            id: String(albumId),
            title: result.collectionName ?? "Unknown",
            artist: result.artistName ?? "Unknown",
            artistId: result.artistId,
            artworkUrlString: result.artworkUrl100,
            releaseDateString: result.releaseDate,
            totalTimeMillis: totalMillis > 0 ? totalMillis : nil,
            discCount: result.discCount,
            isExplicit: result.collectionExplicitness == "explicit"
        )
        
        for track in tracks {
            let newTrack = Track(
                id: String(track.trackId ?? UUID().hashValue),
                title: track.trackName ?? "Unknown",
                trackNumber: track.trackNumber ?? 0,
                discNumber: track.discNumber ?? 1,
                trackTimeMillis: track.trackTimeMillis,
                isExplicit: track.trackExplicitness == "explicit"
            )
            newAlbum.tracks.append(newTrack)
        }
        
        // Save to Database
        modelContext.insert(newAlbum)
        isAdded = true
    }
    
    // Formatting Helpers
    private var formattedYear: String {
        guard let dateString = result.releaseDate else { return "" }
        let formatter = ISO8601DateFormatter()
        if let date = formatter.date(from: dateString) {
            let outFormatter = DateFormatter()
            outFormatter.dateFormat = "yyyy"
            return outFormatter.string(from: date)
        }
        return ""
    }
    
    private var formattedExactDate: String? {
        guard let dateString = result.releaseDate else { return nil }
        let formatter = ISO8601DateFormatter()
        if let date = formatter.date(from: dateString) {
            let outFormatter = DateFormatter()
            outFormatter.dateStyle = .long
            return outFormatter.string(from: date)
        }
        return nil
    }
    
    private var totalDurationString: String {
        let totalMillis = tracks.compactMap { $0.trackTimeMillis }.reduce(0, +)
        if totalMillis == 0 { return "" }
        let minutes = totalMillis / 60000
        return "\(minutes) mins"
    }
    
    private func formattedTrackLength(millis: Int?) -> String {
        guard let millis = millis, millis > 0 else { return "" }
        let totalSeconds = millis / 1000
        let minutes = totalSeconds / 60
        let seconds = totalSeconds % 60
        return String(format: "%d:%02d", minutes, seconds)
    }
}
