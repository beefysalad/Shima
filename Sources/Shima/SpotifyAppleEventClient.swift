import AppKit
import ShimaCore

/// `SpotifyClient` over Apple Events. Sends nothing without a live Spotify pid, never launches Spotify.
@MainActor
final class SpotifyAppleEventClient: SpotifyClient {
    var onEvent: (@MainActor (SpotifyEvent) -> Void)?
    private let scripting: any SpotifyScriptingClient
    private let pidProvider: @MainActor () -> Int32?
    private var gate = SpotifyRequestGate()

    init(scripting: any SpotifyScriptingClient = SpotifyScripting(),
         pidProvider: @escaping @MainActor () -> Int32? = { SpotifyAppleEventClient.spotifyPID() }) {
        self.scripting = scripting
        self.pidProvider = pidProvider
    }

    static func spotifyPID() -> pid_t? {
        NSRunningApplication.runningApplications(withBundleIdentifier: "com.spotify.client")
            .first { !$0.isTerminated }?.processIdentifier
    }

    func refresh() {
        guard let pid = pidProvider() else { return }
        guard let ticket = gate.request(pid: pid) else {
            Log.spotify.info("spotify refresh coalesced")
            return
        }
        run(ticket)
    }

    func send(_ command: SpotifyCommand) {
        guard let pid = pidProvider() else { return }
        let ticket = gate.ticket(pid: pid)
        scripting.command(command, pid: pid) { [weak self] result in
            Task { @MainActor in self?.commandFinished(command, ticket, result) }
        }
    }

    func seek(to position: TimeInterval) {
        guard let pid = pidProvider(), position.isFinite, position >= 0 else { return }
        let ticket = gate.ticket(pid: pid)
        scripting.seek(to: position, pid: pid) { [weak self] result in
            Task { @MainActor in self?.seekFinished(ticket, result) }
        }
    }

    func invalidate() {
        gate.invalidate()
    }

    private func run(_ ticket: SpotifyRequestGate.Ticket) {
        Log.spotify.info("spotify refresh seq=\(ticket.seq, privacy: .public) pid=\(ticket.pid, privacy: .public)")
        scripting.snapshot(pid: ticket.pid) { [weak self] result, date, consistent in
            Task { @MainActor in self?.finished(ticket, result, date, consistent) }
        }
    }

    private func finished(_ ticket: SpotifyRequestGate.Ticket, _ result: Result<SpotifyReading, SpotifyScriptError>, _ date: Date, _ consistent: Bool) {
        let outcome = gate.finish(ticket, currentPid: pidProvider(), consistent: consistent)
        var suffix = ""
        if case let .failure(error) = result { suffix = " error=\(error.code)" }
        if !consistent { suffix += " inconsistent" }
        Log.spotify.info("spotify result seq=\(ticket.seq, privacy: .public) applied=\(outcome.apply, privacy: .public)\(suffix, privacy: .public)")
        if outcome.apply {
            switch result {
            case let .success(reading): onEvent?(.reading(reading, source: .script, at: date))
            case .failure(.permissionDenied): onEvent?(.permissionDenied)
            case .failure: onEvent?(.refreshFailed)  // didTerminate is the authority for "not running"; a timeout waits for the next broadcast or open
            }
        } else if !consistent, outcome.next == nil {
            onEvent?(.refreshFailed)  // the one re-read was not possible or also inconsistent
        }
        if let next = outcome.next { run(next) }
    }

    private func commandFinished(_ command: SpotifyCommand, _ ticket: SpotifyRequestGate.Ticket, _ result: Result<Void, SpotifyScriptError>) {
        let outcome = gate.finish(ticket, currentPid: pidProvider())
        var status = "ok"
        if case let .failure(error) = result {
            status = "error=\(error.code)"
            if outcome.apply, error == .permissionDenied { onEvent?(.permissionDenied) }
        }
        let succeeded: Bool
        if case .success = result { succeeded = true } else { succeeded = false }
        Log.spotify.info("spotify command result \(command.rawValue, privacy: .public) seq=\(ticket.seq, privacy: .public) \(status, privacy: .public)")
        if succeeded, outcome.apply { onEvent?(.commandSucceeded(command)) }
    }

    private func seekFinished(_ ticket: SpotifyRequestGate.Ticket, _ result: Result<Void, SpotifyScriptError>) {
        let outcome = gate.finish(ticket, currentPid: pidProvider())
        guard outcome.apply else { return }
        switch result {
        case .success: refresh()
        case .failure(.permissionDenied): onEvent?(.permissionDenied)
        case .failure: break
        }
    }

}
