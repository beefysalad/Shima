import Foundation

public struct SpotifyQueueTrack: Equatable, Sendable, Identifiable {
    public let id: String
    public let title: String
    public let artist: String
    public let artworkURL: URL?

    public init(id: String, title: String, artist: String, artworkURL: URL? = nil) {
        self.id = id
        self.title = title
        self.artist = artist
        self.artworkURL = artworkURL
    }
}
