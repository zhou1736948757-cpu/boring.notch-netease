# Boring Notch NetEase Cloud Music edition

This is an unofficial modification of
[TheBoredTeam/boring.notch](https://github.com/TheBoredTeam/boring.notch), distributed under
the GNU General Public License v3.0.

## What this edition adds

- Displays the current NetEase Cloud Music song, artist, album, artwork, and estimated progress.
- Supports play/pause, previous track, and next track from Boring Notch.
- Keeps the existing Apple Music, Spotify, and YouTube Music controller options.

## Setup

1. Install and open the macOS NetEase Cloud Music app.
2. Open Boring Notch settings and select `NetEase Cloud Music (网易云音乐)` as the music controller.
3. When macOS asks, grant this exact copy of `boringNotch.app` access under
   **System Settings > Privacy & Security > Accessibility**.
4. Restart Boring Notch after granting access, then start playing a song in NetEase Cloud Music.

If both the official app and this modified app are installed, macOS may display two identically
named Accessibility entries. Remove stale entries and add the exact app copy you are launching.
Replacing or re-signing the app may require granting Accessibility access again.

## macOS security warning

The downloadable build is ad-hoc signed rather than notarized by Apple. On first launch, try
right-clicking the app and choosing **Open**. If macOS still blocks it, use
**System Settings > Privacy & Security > Open Anyway**.

Only after downloading from a release you trust, you can remove quarantine from this app alone:

```bash
xattr -dr com.apple.quarantine /Applications/boringNotch.app
```

Do not disable Gatekeeper globally.

## Known limitations

- Track metadata is read from NetEase Cloud Music's local history database and refreshed about
  once per second. A future NetEase update could change that database format.
- Playback progress is estimated because NetEase does not expose a public macOS playback API.
- Seeking, per-app volume, favorite, and repeat controls are unavailable.
- This integration targets the NetEase app with bundle identifier `com.netease.163music`.
- The downloadable build is currently Apple Silicon (`arm64`) only.

## Source and license

The complete corresponding source is included in this repository. Modifications are marked by
the repository history and this document. The project remains licensed under GPL-3.0; see
[LICENSE](LICENSE). Boring Notch and its original assets belong to their respective authors.
