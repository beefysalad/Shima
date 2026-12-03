import Foundation
import Testing
@testable import ShimaCore

@Suite struct SpotifyQueueTests {
    @Test func queueTrackStoresItsIdentityAndMetadata() {
        let artworkURL = URL(string: "https://example.com/cover.jpg")!
        let track = SpotifyQueueTrack(
            id: "track-id", title: "Track", artist: "Artist", artworkURL: artworkURL)

        #expect(track.id == "track-id")
        #expect(track.title == "Track")
        #expect(track.artist == "Artist")
        #expect(track.artworkURL == artworkURL)
        #expect(track == SpotifyQueueTrack(
            id: "track-id", title: "Track", artist: "Artist", artworkURL: artworkURL))
    }
}
