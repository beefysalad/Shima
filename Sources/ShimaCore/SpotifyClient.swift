import Foundation

@MainActor public protocol SpotifyClient: AnyObject {
    var onEvent: (@MainActor (SpotifyEvent) -> Void)? { get set }
    func refresh()
    func send(_ command: SpotifyCommand)
    func seek(to position: TimeInterval)
    func invalidate()
}

public extension SpotifyClient {
    func seek(to position: TimeInterval) {}
}
