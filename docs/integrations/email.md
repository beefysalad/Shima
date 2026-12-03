# Email — Gmail first

Email is a provider-neutral section. The first release supports one Gmail account, Inbox headers (read and unread, across every category), browser links, and silent island pop-ups. It does not read bodies or attachments, send mail, or change read status. Opening a message in Gmail may change its status there.

## Configure a development build

1. Create/select a project in Google Cloud and enable the Gmail API.
2. Configure Google Auth Platform branding and audience. During testing, add your Google account as a test user.
3. Add the restricted scope `https://www.googleapis.com/auth/gmail.metadata` under Data Access.
4. Create an OAuth client of type **Desktop app**, not Web or iOS. Download its configuration and keep it outside the repository.
5. Set `SHIMA_GOOGLE_CLIENT_ID` to the desktop client ID. Set `SHIMA_GOOGLE_CLIENT_SECRET` if supplied by Google. Launch `swift run Shima` with those environment variables, or run `scripts/bundle.sh` with them to embed the public desktop client configuration in the app's Info.plist before signing. End users do not enter these values.
6. Open Settings → Email → Connect Gmail and complete sign-in in your browser.

Without configuration, Connect Gmail is disabled and the UI explains that this build isn't configured. No placeholder credentials are shipped. Desktop apps cannot protect an embedded client secret; PKCE, state validation and a short-lived listener bound only to 127.0.0.1 protect the sign-in flow. The local callback uses an ephemeral port and times out after three minutes. Refresh/access tokens and account identity are stored in macOS Keychain. Headers are held in memory, not persisted or logged.

Public distribution needs the applicable Google restricted-scope verification and consent-screen/privacy-policy work. External apps in Testing may receive short-lived refresh tokens; reconnecting during development may be expected. A stable signing identity is recommended for predictable Keychain access across updates.

References: [Desktop OAuth](https://developers.google.com/identity/protocols/oauth2/native-app), [Gmail scopes](https://developers.google.com/workspace/gmail/api/auth/scopes), [Synchronization](https://developers.google.com/workspace/gmail/api/guides/sync).

## Behavior

- Check roughly every 60 seconds while the screen and system are awake, unlocked, and the user session is active, even when the island is collapsed. Pause while unavailable and check on return. Network failures back off to at most 15 minutes.
- Keep up to 20 recent Inbox headers (read and unread, across every category); the compact native panel shows four rows, or three with an error line, plus an overflow link. Gmail's Inbox label supplies the total message count and a separate unread count; the list is never filtered by read status. Native dimensions remain 440 × 200 pt.
- Synchronize using paginated Gmail history, then reload the bounded inbox list. Only message-addition records can create pop-ups; marking old mail unread does not. Deleted messages are skipped. An expired history cursor silently rebuilds the baseline.
- First connection, reconnection, and app launch establish a silent baseline. History is kept only for the running session. This avoids re-announcing an old backlog on launch.
- Arrivals merge into one mail peek. While expanded or showing another kind of peek, skip the pop-up and show an Email tab dot instead. Viewing Email clears the dot. Hovering a mail peek targets Email; other peeks keep their previous behavior. No sound.
- Privacy toggle hides sender and subject in pop-ups, including an already-visible peek. Lock, disconnect and authorization failure remove a mail peek. Disconnect clears memory and Keychain credentials and attempts Google token revocation; revocation is best effort when offline.
- Messages and inbox links select the connected account using `authuser`. Browser session/account selection and direct-thread routing must be checked with a real account before release.

## Verification

`swift test` covers baseline/arrival deduplication, offline retention, authorization failure, stale results after disconnect, availability gating, PKCE and callback state checks, metadata-only requests, paginated history, expired history and refresh failure. HTTP tests use an isolated URLProtocol fixture, never a real mailbox or Keychain.

`scripts/render-email.sh` renders native inbox, empty, disconnected, offline, reconnect, Settings and normal/private peek states without showing a window. `scripts/verify-view-layout.sh` checks existing native view geometry.

For interactive testing, launch with `SHIMA_FAKE_EMAIL=1`. Then use `swift scripts/drive.swift 'fake-email arrive'` (or `burst`, `empty`, `offline`, `online`, `revoke`, `connect`, `disconnect`). These commands affect fake-email processes only. Run an isolated instance to avoid overlapping islands.

Hands-on checks still required with configured Google credentials: consent and denial, browser cancellation/timeout, token refresh after expiry, app restart/Keychain persistence, read/archive updates made in Gmail, correct message/account browser links, disconnect revocation, sleep/wake and lock/unlock delivery, and signed release behavior. Fake checks do not certify real Google authorization.

## Keep macOS permission grants across local builds

Ad-hoc signatures identify a specific build; rebuilding can cause macOS to request Bluetooth, Calendar, Camera or Automation permission again. Use one consistent Apple Development identity for local builds:

```sh
security find-identity -v -p codesigning
git config --local shima.signingIdentity 'Apple Development: your identity from the list'
```

Both `scripts/bundle.sh` and `scripts/install.sh` read this per-checkout setting. An explicit `SHIMA_SIGN_ID` overrides it. The identity preference is stored in `.git/config`, not committed. Keep using `/Applications/Shima.app`; launching a raw `swift run` executable bypasses the signed bundle. When switching from ad-hoc to certificate signing, macOS may ask once more for permissions or Keychain access. Do not reset TCC grants as routine maintenance.

Apple explains how the designated requirement preserves app identity in [TN3127](https://developer.apple.com/documentation/technotes/tn3127-inside-code-signing-requirements/).
