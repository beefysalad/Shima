# Spotify Up Next

Up Next is optional. The existing local Spotify player works without a Spotify Developer app or Web API sign-in. When the Web API returns queued tracks, the expanded Music section displays up to four. If the account has no queue or Spotify refuses queue access, Shima keeps the existing player layout.

## Spotify Developer app setup

1. Open the [Spotify Developer Dashboard](https://developer.spotify.com/dashboard) and sign in with the account that will own the developer app.
2. Choose **Create app**, give it a name and description, accept Spotify's terms, and select **Web API**.
3. Open the app's settings and add this Redirect URI exactly:

   ```text
   shima-spotify://spotify/callback
   ```

   This is Shima's registered macOS URL scheme. Spotify documents support for custom-scheme redirects; the app validates the OAuth state and PKCE verifier when macOS returns the callback.

4. Copy the app's **Client ID**. Do not copy or enter the Client Secret; Shima uses Authorization Code with PKCE and does not need a secret.
5. In Shima, open **Settings → Music → Up Next**, paste the Client ID, and choose **Connect Spotify**. Approve the read-only playback permissions in the browser.

Spotify currently requires the developer app owner to have an active Premium subscription for Development Mode apps. The integration is intended for personal use. Spotify's development mode currently limits an app to five authorized users. See Spotify's [quota-mode rules](https://developer.spotify.com/documentation/web-api/concepts/quota-modes).

## Data and behavior

- Sign-in uses OAuth Authorization Code with PKCE and a random `state`. macOS routes the custom-scheme callback to Shima. Access tokens are held in memory; refresh tokens are kept in macOS Keychain.
- Shima requests only `user-read-playback-state` and `user-read-currently-playing`, and calls `GET /me/player/queue` when Spotify changes tracks or the island opens. It does not poll the queue.
- Queue results are not cached to disk. Disconnect removes the refresh token and clears the displayed queue.
- The local Apple Events integration remains responsible for now playing and playback controls. Its progress slider seeks by setting Spotify's writable local player position.
- Spotify's queue endpoint is authoritative for Premium queue access. An empty queue, unsupported playback state, Free account response, expired authorization, or request failure leaves Up Next hidden and the existing player unchanged.

Spotify's official docs: [PKCE flow](https://developer.spotify.com/documentation/web-api/tutorials/code-pkce-flow), [OAuth security migration and custom schemes](https://developer.spotify.com/blog/2025-02-12-increasing-the-security-requirements-for-integrating-with-spotify), [Get Queue](https://developer.spotify.com/documentation/web-api/reference/get-queue).

## Hands-on verification

After adding a Client ID and signing in, confirm that a Premium account with queued tracks shows Up Next; a Free or disconnected account retains the current player layout; queue changes appear after opening the island or changing tracks; Disconnect clears the queue; and dragging the progress slider seeks Spotify. Fake Spotify mode can check the seek control without launching or commanding the real Spotify app.
