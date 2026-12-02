# Focus timer acceptance

Native Focus section (Pomodoro) built on `FocusTimer` (deadline based). Mockup: `mockup/index.html`, "Focus timer".

## Automated (passing 2026-12-02)
- `swift test`: presentation text, completion policy (banner only while collapsed, sound setting, stale phases stay quiet), settings round trip, wing widths.
- `scripts/verify-view-layout.sh`: renders the section ready, running and in a break (orange vs green), and the collapsed countdown wing.
- Fake run: `SHIMA_FAKE_FOCUS=1 scripts/run.sh`, then `swift scripts/drive.swift "fake-focus start|pause|resume|skip|reset|cycle|last5|finish"`. `last5` jumps a fake clock to 5 s left; the log shows `countdown desired=true`, one `phase done`, `peek shown focus`, then the wing shrinks.

## Open (hands-on)
- [ ] Hover the real island with a running session: the ring, Pause, Skip, Reset and the next-phase line behave as in the mockup.
- [ ] Let a real phase end while collapsed: banner for 4 s and a soft sound; with the island open on another section: no banner, dot on the Focus icon (or the dots button); on Focus: a status line.
- [ ] Sleep the Mac mid-phase and wake it after the deadline: the phase ends at once, quietly if more than 2 minutes late.
- [ ] Settings > Focus: lengths, sessions, countdown, sound, auto-start persist across relaunch; a running phase keeps its length until it ends.
- [ ] Countdown wing with Spotify playing: equalizer and time fit side by side.
- [ ] With the installed Shima not running, `verify-peek.sh`, `verify-live-hover.sh`, `verify-alignment.sh` (the idle wing math changed).
