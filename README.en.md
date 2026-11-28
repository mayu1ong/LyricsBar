<p align="center">
  <img src=".github/assets/icon.png" width="160" alt="LyricsBar icon">
</p>

<h1 align="center">LyricsBar</h1>

<p align="center">
  Synced lyrics in your Mac's menu bar, line by line, for Apple Music and Spotify.
</p>

<p align="center">
  <a href="README.md">简体中文</a> · English
</p>

---

LyricsBar sits in the menu bar and shows the line being sung in the song that's playing, moving on in time with the music. Click it for a small panel with the cover, progress and playback controls.

> [!NOTE]
> **Translations are Chinese only.** Besides the original lyrics, LyricsBar can show a Chinese translation (from NetEase Cloud Music) when one exists. No other translation languages are offered. The app's interface is also in Chinese.

## Features

- **Line-by-line lyrics** in a fixed-width slot. Lines too long to fit scroll at the pace they're sung and finish before the next one.
- **Three display modes**: original, translation, or translation with the original underneath.
- **Intros and instrumental breaks**: the song title and credits during the intro, and three dots during breaks of 8 seconds or more.
- **Panel**: cover, progress bar, previous / play-pause / next, and the current line with its neighbours.
- **Hover controls** (optional): ⏮ ⏯ ⏭ right in the menu bar while the pointer is over it.
- **Two lyric sources**, [LRCLIB](https://lrclib.net) and NetEase Cloud Music. LyricsBar picks the better match and falls back to the other when a match looks wrong. Lyrics are cached on your Mac.
- **Japanese titles**: Apple Music often shows Japanese songs under romanized names, which lyric sites don't know. LyricsBar can look up the original name and search again (see [Privacy](#privacy)).
- Adjustable font, size and width; launch at login.

## Requirements

- A Mac with Apple silicon
- macOS 14 or later
- Apple Music or Spotify (the desktop app)

## Install

1. Download `LyricsBar.zip` from [Releases](../../releases/latest) and unzip it (Safari does this for you).
2. Drag `LyricsBar.app` into your Applications folder.
3. Double-click it. LyricsBar isn't notarized by Apple, so the first time macOS blocks it with a message that it can't verify the app. Click Done.
4. Open System Settings → Privacy & Security and scroll down to Security. You'll see "LyricsBar was blocked". Click **Open Anyway** and confirm with your password.
5. LyricsBar appears in the menu bar. From now on it opens normally.

The first time a song plays, macOS asks whether LyricsBar may control Music or Spotify: allow it, that's how LyricsBar reads the playback position.

<details>
<summary>Why it's blocked</summary>

To skip this warning, Apple requires developers to join its paid developer program and send each app to Apple for checking (notarization). LyricsBar is a free personal project and isn't notarized. All the code is here: you can read it or [build it yourself](#build-from-source).

If you prefer Terminal, this command replaces steps 3 and 4 by removing the "downloaded from the internet" mark:

```bash
xattr -dr com.apple.quarantine /Applications/LyricsBar.app
```

</details>

To update, download the new version, replace the old one in Applications, and repeat steps 3 and 4 once. Your settings and cache are kept.

Keep it in Applications: elsewhere, menu bar managers such as Hidden Bar can't keep it visible on macOS 27.

## Privacy

LyricsBar has no account, no analytics and no server of its own. It only sends what is needed to find lyrics:

| Sent to | What | When |
|---|---|---|
| [LRCLIB](https://lrclib.net) and NetEase Cloud Music | Title and artist | Each new song not already cached |
| Apple's public [iTunes Search API](https://performance-partners.apple.com/search-api) | Title and artist, then the song's catalogue ID | Only for songs from the Apple Music catalogue, when the romanized name finds no good match |

Songs you imported yourself and songs played in Spotify are never sent to Apple. Requests carry no cookies or account details. The cache lives in `~/Library/Application Support/LyricsBar/`.

## Build from source

Needs macOS 14+ and Swift 6. The Command Line Tools are enough; Xcode isn't required.

```bash
./scripts/build-app.sh   # builds build/LyricsBar.app and build/LyricsBar.zip
open build/LyricsBar.app
./scripts/test.sh        # runs the tests
```

## Acknowledgements

Lyrics come from [LRCLIB](https://lrclib.net) and NetEase Cloud Music, and belong to their respective owners. LyricsBar is not affiliated with Apple, Spotify or NetEase.

## License

The code is released under the [MIT License](LICENSE). Lyrics are not part of this project and are not covered by it.
