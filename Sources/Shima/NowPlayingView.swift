import SwiftUI
import ShimaCore

/// Display content stays mounted for the island cross-fade; the timeline does not.
struct NowPlayingView: View {
    let state: AppState
    let media: IslandMedia
    let onCommand: @MainActor (SpotifyCommand) -> Void
    let onSeek: @MainActor (TimeInterval) -> Void
    @State private var scrubFraction: Double?

    private var showingQueue: Bool { state.spotifyUpNext != nil }
    private var visibleQueue: [SpotifyQueueTrack]? {
        guard let queue = state.spotifyUpNext,
              let current = state.nowPlaying,
              let first = queue.first,
              isCurrentTrack(first, current) else { return state.spotifyUpNext }
        return Array(queue.dropFirst())
    }
    private var playerColumn: CGRect {
        showingQueue ? CGRect(x: 106, y: 44, width: 164, height: 140) : NowPlayingLayout.column
    }
    private var progressTop: CGFloat { showingQueue ? 113 : NowPlayingLayout.progressTop }
    private var timesTop: CGFloat { showingQueue ? 122 : NowPlayingLayout.timesTop }

    var body: some View {
        ZStack(alignment: .topLeading) {
            switch state.content {
            case .track:
                if let nowPlaying = state.nowPlaying {
                    track(nowPlaying)
                }
            case .notRunning:
                status("Spotify is not running")
            case .nothingPlaying:
                status("Nothing playing")
            case .permissionDenied:
                VStack(spacing: 6) {
                    Text("shima can't control Spotify")
                        .font(.system(size: 13))
                        .foregroundStyle(Color.white.opacity(0.85))
                    Text("Allow it in System Settings › Privacy & Security › Automation")
                        .font(.system(size: 11.5))
                        .foregroundStyle(Color.white.opacity(0.5))
                        .multilineTextAlignment(.center)
                }
                .frame(width: IslandLayout.expanded.width - 28, height: IslandLayout.expanded.height - 32)
                .position(x: IslandLayout.expanded.width / 2, y: 32 + (IslandLayout.expanded.height - 32) / 2)
            }
        }
        .frame(width: IslandLayout.expanded.width, height: IslandLayout.expanded.height)
    }

    private func track(_ nowPlaying: NowPlaying) -> some View {
        ZStack(alignment: .topLeading) {
            artwork
                .frame(width: showingQueue ? 80 : NowPlayingLayout.artwork.width,
                       height: showingQueue ? 80 : NowPlayingLayout.artwork.height)
                .clipShape(RoundedRectangle(cornerRadius: NowPlayingLayout.artworkRadius))
                .position(x: showingQueue ? 56 : NowPlayingLayout.artwork.midX,
                          y: showingQueue ? 101 : NowPlayingLayout.artwork.midY)

            HStack(spacing: 5) {
                BrandLogo(name: "SpotifyGreen")
                    .frame(width: 12, height: 12)
                    .accessibilityHidden(true)
                Text(nowPlaying.state == .playing ? "Playing on Spotify" : "Paused on Spotify")
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(Color.white.opacity(0.6))
            }
            .frame(width: playerColumn.width, height: 14, alignment: .leading)
            .position(x: playerColumn.midX, y: showingQueue ? 49 : NowPlayingLayout.sourceTop + 7)

            Text(nowPlaying.title)
                .font(.system(size: showingQueue ? 14 : NowPlayingLayout.titleSize, weight: .semibold))
                .foregroundStyle(.white)
                .lineLimit(1)
                .truncationMode(.tail)
                .frame(width: playerColumn.width, height: 20, alignment: .leading)
                .position(x: playerColumn.midX, y: showingQueue ? 72 : NowPlayingLayout.titleRect.midY)

            Text(nowPlaying.album.isEmpty ? nowPlaying.artist : "\(nowPlaying.artist) · \(nowPlaying.album)")
                .font(.system(size: NowPlayingLayout.artistSize))
                .foregroundStyle(Color.white.opacity(0.6))
                .lineLimit(1)
                .truncationMode(.tail)
                .frame(width: playerColumn.width, height: 16, alignment: .leading)
                .position(x: playerColumn.midX, y: showingQueue ? 91 : NowPlayingLayout.artistTop + 8)

            if state.mode == .expanded && nowPlaying.state == .playing {
                TimelineView(.periodic(from: .now, by: 1)) { context in
                    let _ = Log.spotify.debug("progress tick")
                    progressRow(nowPlaying, at: context.date)
                }
            } else {
                progressRow(nowPlaying, at: Date())
            }
            if let queue = visibleQueue {
                queuePanel(queue)
            }
        }
        .overlay(alignment: .topLeading) { controls(nowPlaying) }
        .frame(width: IslandLayout.expanded.width, height: IslandLayout.expanded.height)
        .onChange(of: nowPlaying.trackID) { _, _ in scrubFraction = nil }
    }

    private func controls(_ nowPlaying: NowPlaying) -> some View {
        ZStack(alignment: .topLeading) {
            controlButton(.previous, symbol: "backward.fill", size: 13)
            controlButton(.playPause, symbol: nowPlaying.state == .playing ? "pause.fill" : "play.fill", size: 14)
                .background {
                    let r = controlRect(.playPause)
                    Circle().fill(Color.white.opacity(0.12))
                        .frame(width: r.width, height: r.height)
                        .position(x: r.midX, y: r.midY)
                }
            controlButton(.next, symbol: "forward.fill", size: 13)
        }
        .frame(width: IslandLayout.expanded.width, height: IslandLayout.expanded.height, alignment: .topLeading)
        .allowsHitTesting(state.mode == .expanded && state.content == .track)
    }

    private func controlButton(_ command: SpotifyCommand, symbol: String, size: CGFloat) -> some View {
        let r = controlRect(command)
        return Button { onCommand(command) } label: {
            Image(systemName: symbol)
                .font(.system(size: size))
                .foregroundStyle(.white)
                .frame(width: r.width, height: r.height)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(command == .previous ? "Previous track" : command == .next ? "Next track" : nowPlayingControlLabel)
        .frame(width: r.width, height: r.height)
        .position(x: r.midX, y: r.midY)
    }

    private var nowPlayingControlLabel: String {
        state.nowPlaying?.state == .playing ? "Pause" : "Play"
    }

    private var artwork: some View {
        Group {
            if let image = media.artwork {
                Image(nsImage: image)
                    .resizable()
                    .aspectRatio(contentMode: .fill)
            } else {
                RoundedRectangle(cornerRadius: NowPlayingLayout.artworkRadius)
                    .fill(Color.white.opacity(0.18))
                    .overlay {
                        Image(systemName: "music.note")
                            .font(.system(size: 32))
                            .foregroundStyle(Color.white.opacity(0.6))
                    }
            }
        }
        .accessibilityHidden(true)
    }

    private func progressRow(_ nowPlaying: NowPlaying, at date: Date) -> some View {
        let position = nowPlaying.position(at: date)
        let fraction = scrubFraction ?? PlaybackTime.fraction(position: position, duration: nowPlaying.duration)
        let displayedPosition = nowPlaying.duration * fraction
        return ZStack(alignment: .topLeading) {
            Capsule()
                .fill(Color.white.opacity(0.18))
                .overlay(alignment: .leading) {
                    Capsule()
                        .fill(.white)
                        .frame(width: playerColumn.width * fraction)
                }
                .frame(width: playerColumn.width, height: NowPlayingLayout.progressHeight)
                .position(x: playerColumn.midX, y: progressTop + NowPlayingLayout.progressHeight / 2)
                .accessibilityHidden(true)

            Slider(value: Binding(
                get: { scrubFraction ?? PlaybackTime.fraction(position: position, duration: nowPlaying.duration) },
                set: { scrubFraction = $0 }
            ), in: 0...1, onEditingChanged: { editing in
                if editing {
                    scrubFraction = fraction
                } else {
                    let target = (scrubFraction ?? fraction) * nowPlaying.duration
                    scrubFraction = nil
                    if state.nowPlaying?.trackID == nowPlaying.trackID { onSeek(target) }
                }
            })
            .tint(.clear)
            .opacity(0.001)
            .frame(width: playerColumn.width, height: 20)
            .position(x: playerColumn.midX, y: progressTop + NowPlayingLayout.progressHeight / 2)
            .accessibilityLabel("Playback position")
            .accessibilityValue("\(PlaybackTime.elapsed(displayedPosition)) of \(PlaybackTime.elapsed(nowPlaying.duration))")
            .allowsHitTesting(state.mode == .expanded && state.selectedTab == .music)

            HStack {
                Text(PlaybackTime.elapsed(displayedPosition))
                Spacer(minLength: 0)
                Text(PlaybackTime.remaining(position: displayedPosition, duration: nowPlaying.duration))
            }
            .font(.system(size: NowPlayingLayout.timesSize))
            .monospacedDigit()
            .foregroundStyle(Color.white.opacity(0.45))
            .frame(width: playerColumn.width, height: 14)
            .position(x: playerColumn.midX, y: timesTop + 7)
        }
        .frame(width: IslandLayout.expanded.width, height: IslandLayout.expanded.height)
    }

    private func queuePanel(_ queue: [SpotifyQueueTrack]) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text("UP NEXT")
                .font(.system(size: 9, weight: .semibold))
                .tracking(0.6)
                .foregroundStyle(Color.white.opacity(0.48))
                .frame(height: 14, alignment: .leading)
            if queue.isEmpty {
                Text("Queue is empty")
                    .font(.system(size: 10))
                    .foregroundStyle(Color.white.opacity(0.48))
                    .lineLimit(2)
            } else {
                ForEach(Array(queue.prefix(4))) { item in
                    HStack(spacing: 6) {
                        AsyncImage(url: item.artworkURL) { image in
                            image.resizable().aspectRatio(contentMode: .fill)
                        } placeholder: {
                            RoundedRectangle(cornerRadius: 4).fill(Color.white.opacity(0.1))
                                .overlay { Image(systemName: "music.note").font(.system(size: 9)).foregroundStyle(.white.opacity(0.4)) }
                        }
                        .frame(width: 22, height: 22)
                        .clipShape(RoundedRectangle(cornerRadius: 4))
                        VStack(alignment: .leading, spacing: 1) {
                            Text(item.title).font(.system(size: 10, weight: .medium)).foregroundStyle(.white.opacity(0.9)).lineLimit(1)
                            Text(item.artist).font(.system(size: 9)).foregroundStyle(.white.opacity(0.5)).lineLimit(1)
                        }
                        Spacer(minLength: 0)
                    }
                    .frame(height: 25)
                }
            }
            Spacer(minLength: 0)
        }
        .frame(width: 140, height: 142, alignment: .topLeading)
        .position(x: 352, y: 116)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Up next")
    }

    private func controlRect(_ command: SpotifyCommand) -> CGRect {
        guard showingQueue else { return NowPlayingLayout.controlRect(command) }
        let x = playerColumn.midX - 58
        return switch command {
        case .previous: CGRect(x: x, y: 153, width: 28, height: 28)
        case .playPause: CGRect(x: x + 42, y: 151, width: 32, height: 32)
        case .next: CGRect(x: x + 88, y: 153, width: 28, height: 28)
        }
    }

    private func isCurrentTrack(_ queued: SpotifyQueueTrack, _ current: NowPlaying) -> Bool {
        let queuedID = queued.id
            .replacingOccurrences(of: "spotify:track:", with: "", options: .caseInsensitive)
            .lowercased()
        let currentID = current.trackID
            .replacingOccurrences(of: "spotify:track:", with: "", options: .caseInsensitive)
            .lowercased()
        if queuedID == currentID { return true }

        let locale = Locale(identifier: "en_US_POSIX")
        let queuedTitle = queued.title.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: locale)
        let currentTitle = current.title.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: locale)
        let queuedArtist = queued.artist.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: locale)
        let currentArtist = current.artist.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: locale)
        return !queuedTitle.isEmpty && queuedTitle == currentTitle && queuedArtist == currentArtist
    }

    private func status(_ message: String) -> some View {
        Text(message)
            .font(.system(size: 13))
            .foregroundStyle(Color.white.opacity(0.6))
            .frame(width: IslandLayout.expanded.width - 28, height: IslandLayout.expanded.height - 32)
            .position(x: IslandLayout.expanded.width / 2, y: 32 + (IslandLayout.expanded.height - 32) / 2)
    }
}
