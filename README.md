# Orbit

[![Build and test](https://github.com/zeroche22/Orbit/actions/workflows/ci.yml/badge.svg?branch=main)](https://github.com/zeroche22/Orbit/actions/workflows/ci.yml) · [MIT license](LICENSE) · [Changelog](CHANGELOG.md) · [Roadmap](ROADMAP.md)

Orbit puts music controls, a clipboard shelf and system stats around your MacBook’s notch. Hover to expand the panel. When you pause the music, the compact view can switch from artwork and a visualizer to CPU, memory and network usage.

<p align="center"><img src="docs/images/orbit.gif" width="564" alt="Orbit expands from the notch and switches between Player, Clipboard and System with sample data"></p>

## Downloads

**Apple Silicon · macOS 14.2 or newer** · No build tools or Terminal required.

| Download | What you get |
| --- | --- |
| [Orbit 0.9.4 for Mac](https://github.com/zeroche22/Orbit/releases/download/v0.9.4/Orbit-0.9.4-macOS-arm64.zip) | The ready-to-run app with the OrbitMusic helper |
| [Orbit for YouTube Music 1.2](https://github.com/zeroche22/Orbit/releases/download/v0.9.4/Orbit-YouTube-Music-1.2.zip) | Optional unpacked extension for Google Chrome |

[Release notes and SHA-256 checksums](https://github.com/zeroche22/Orbit/releases/tag/v0.9.4)

### A closer look

| [Player](docs/images/player.png) | [Clipboard](docs/images/clipboard.png) | [System](docs/images/system.png) |
| --- | --- | --- |
| ![Playback and seeking](docs/images/player.png) | ![File drop area and clipboard history](docs/images/clipboard.png) | ![Resource and network meters](docs/images/system.png) |

These previews use the app’s SwiftUI views with sample data. Orbit also supports Lock Screen playback controls and two-finger trackpad gestures.

## Install Orbit

1. Download the **Orbit 0.9.4 for Mac** ZIP above. Double-click it in Finder to extract `Orbit.app` if your browser hasn't already done so.
2. Drag **Orbit** into **Applications**. If you already have a copy, quit it first using **Quit Orbit**.
3. Open Orbit from Applications. Look for the capsule icon in the menu bar.

**First launch on macOS.** This build is ad hoc signed and has not been notarized by Apple. If macOS says it cannot verify the developer, review [Apple's guidance](https://support.apple.com/en-us/102445). Only if you trust the download, go to **System Settings → Privacy & Security → Open Anyway** after the first launch attempt. Stop if macOS reports damage or malware.

Orbit follows macOS language preferences and supports English and Russian. Hover over the notch or select **Player**, **Clipboard**, or **System** from the menu. To start Orbit automatically, select **Launch at Login**.

## Install the Chrome extension for YouTube Music

The optional **Orbit for YouTube Music** extension lets Orbit control the YouTube Music tab directly and display track progress. It supports seeking when the track duration is available. You can use Orbit without the extension for other features, including Spotify and Apple Music controls.

1. Download the **Orbit for YouTube Music** ZIP above and extract it. Move the **Orbit-YouTube-Music** folder somewhere permanent, such as Documents.
2. Click the Orbit menu bar icon and select **Connect Chrome…**. Orbit registers its bundled helper for your macOS account. Wait for the confirmation **OrbitMusic registered**.
3. In Google Chrome, open `chrome://extensions/`. Turn on **Developer mode** and click **Load unpacked**.
4. Select the extracted **Orbit-YouTube-Music** folder containing `manifest.json`. Keep this folder in place while the extension is installed.
5. Make sure **Orbit for YouTube Music** is enabled. Reload any open YouTube Music tabs and standalone YouTube Music windows.

### Check playback

Open [YouTube Music](https://music.youtube.com/) in Chrome and play a song. Hover over the notch. Check that the title matches, then pause and resume the song from Orbit. For a track with a known duration, drag the progress slider and release it to seek.

If the controls don't respond, check that **Tracks and Artwork** is enabled in Orbit. Choose **Connect Chrome…** again, click the extension's reload button on `chrome://extensions/`, and refresh YouTube Music. If you moved the extension folder, load it again from its new location.

## Settings and privacy

Some features, including Lock Screen controls and trackpad gestures, use private macOS interfaces. Their behavior can change after system updates.

- **Media access.** macOS may request Automation access to read track details or control music apps. Orbit's Chrome fallback checks tab URLs and reads titles for YouTube Music and YouTube. The extension works without enabling JavaScript from Apple Events.
- **YouTube Music.** The extension runs on `music.youtube.com` and sends track details and playback position to the local helper through Chrome Native Messaging. Disable the extension in Chrome to stop this transfer.
- **Artwork.** Orbit downloads cover images from music services. The optional **Look Up Artwork in iTunes…** setting sends the song title and available artist name to Apple to look up missing artwork.
- **Audio visualizer.** **Audio Visualizer** uses system audio capture to analyze five frequency bands. Orbit does not save audio. For Chrome, the visualizer can include sound from other tabs.
- **Clipboard.** Enable history in **Clipboard** before copying. Orbit keeps up to 30 items with a combined limit of 32 MB. Plain text can include sensitive information. Turning history off clears Orbit's list and leaves the system clipboard intact.
- **Lock Screen.** **Lock Screen Player** shows track details and controls when you lock your Mac during playback. Turn it off to keep those details off the Lock Screen.
- **Trackpad.** Toggle **Trackpad Gestures** to enable or disable two-finger gestures along the left edge for brightness, the right edge for volume, and the bottom edge for playback.

## Updates

Download the new app from [Releases](https://github.com/zeroche22/Orbit/releases/latest), quit Orbit, and replace the old app in Applications. If you use the extension, choose **Connect Chrome…** again. To update the extension, replace its files in the same folder, click the reload icon on `chrome://extensions/`, and refresh YouTube Music.

## Build from source (optional)

Install Apple's Command Line Tools with `xcode-select --install` if needed. Then run the following in Terminal.

```sh
git clone https://github.com/zeroche22/Orbit.git
cd Orbit
bash build.sh && ./Install.command
```

The installer copies Orbit to `~/Applications/Orbit.app` and launches it. For extension development, load the repository's `Extension` folder in Chrome.

## Development and testing

Run these commands from the project root.

| Command | Purpose |
| --- | --- |
| `bash build.sh` | Build the optimized app at `build/Orbit.app`. |
| `bash build.sh debug` | Build a debug version at `build/debug/Orbit.app`. |
| `bash Tests/run.sh` | Run Swift and JavaScript checks without a graphical session. Requires Node.js and Python 3. |
| `python3 Tests/bridge_memory.py` | Compare peak memory use of the built helper at 10,000 and 200,000 messages. |
| `build/Orbit.app/Contents/MacOS/Orbit --check` | Run UI checks in a graphical session and save previews under `build/`. |

To test the Chrome extension against the local release build, run `bash Bridge/install.sh` without an argument. This changes Chrome's helper path. This script requires Python 3. Choose **Connect Chrome…** in the installed app when you switch back.

For live playback diagnostics, quit Orbit, start a song, and run `build/Orbit.app/Contents/MacOS/Orbit --live-check`. Add `--preview` to save a screenshot of the player with the current track to `build/player.png`.

## Contributing

[Report an issue](https://github.com/zeroche22/Orbit/issues) or read the [contribution guide](CONTRIBUTING.md) for local setup, tests and pull requests. See the [roadmap](ROADMAP.md) for proposed work.

## License

Orbit and its Chrome extension are available under the [MIT License](LICENSE).
