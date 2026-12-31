# Orbit

Orbit is a native macOS panel that sits around the display notch. Hover over it to control playback, drag files between apps, or check CPU, memory, disk, and network usage. When the panel is collapsed, it can show album art and an audio visualizer during playback, then switch to system stats when you pause.

Orbit also supports a Lock Screen player and two-finger trackpad gestures for brightness, volume, and playback. The app's menus are currently in Russian. This guide includes the labels you'll see on screen.

## Install Orbit

You'll need an **Apple Silicon Mac running macOS 14.2 or later** and Apple's Command Line Tools for Git, Swift, and the macOS SDK.

1. If you don't already have the Command Line Tools, open Terminal and run the following command. Finish the installation before continuing.

   ```sh
   xcode-select --install
   ```

2. Download the source and build the app. Keep the project folder in a permanent location if you plan to use the Chrome extension.

   ```sh
   git clone https://github.com/zeroche22/Orbit.git
   cd Orbit
   bash build.sh
   ```

3. Install and launch Orbit from the same Terminal window.

   ```sh
   ./Install.command
   ```

The installer verifies the locally signed build, copies it to `~/Applications/Orbit.app`, and opens it. To launch it again, use Spotlight or run `open "$HOME/Applications/Orbit.app"`.

**First launch.** Look for the capsule icon in the macOS menu bar. Hover over the notch or select **Плеер** (Player), **Буфер** (Clipboard), or **Система** (System) from the menu. To start Orbit automatically, select **Запускать при входе в систему** (Launch at login).

## Install the Chrome extension for YouTube Music

The optional **Orbit for YouTube Music** extension lets Orbit control the YouTube Music tab directly and display track progress. It supports seeking when the track duration is available. You can use Orbit without the extension for other features, including Spotify and Apple Music controls.

### 1. Connect Chrome to the installed app

You'll need Google Chrome and Python 3. From the `Orbit` project folder, run the following commands.

```sh
bash Bridge/install.sh "$HOME/Applications/Orbit.app"
open -R "$PWD/Extension"
```

The first command registers the app's `OrbitMusic` helper with Chrome for your macOS user. The second reveals the **Extension** folder in Finder.

### 2. Load the extension

1. In Google Chrome, open `chrome://extensions/`.
2. Turn on **Developer mode** and click **Load unpacked**.
3. Select the **Extension** folder highlighted in Finder. It contains `manifest.json`.
4. Check that **Orbit for YouTube Music** is enabled. Reload any open YouTube Music tabs and standalone YouTube Music windows.

Keep the **Extension** folder in place. Chrome loads the extension directly from that folder.

### 3. Check playback

Open [YouTube Music](https://music.youtube.com/) in Chrome and play a song. Hover over the notch. Check that the title matches, then pause and resume the song from Orbit. For a track with a known duration, drag the progress slider and release it to seek.

If the controls don't respond, check that **Треки и обложки** (Tracks and artwork) is enabled in Orbit. Rerun the registration command, click the extension's reload button on `chrome://extensions/`, and refresh YouTube Music. If you moved the project, load the **Extension** folder again from its new location.

## Settings and privacy

- **Media access.** macOS may request Automation access to read track details or control music apps. Orbit's Chrome fallback checks tab URLs and reads titles for YouTube Music and YouTube. The extension works without enabling JavaScript from Apple Events.
- **YouTube Music.** The extension runs on `music.youtube.com` and sends track details and playback position to the local helper through Chrome Native Messaging. Disable the extension in Chrome to stop this transfer.
- **Artwork.** Orbit downloads cover images from music services. The optional **Искать обложки в iTunes…** setting sends the song title and available artist name to Apple to look up missing artwork.
- **Audio visualizer.** **Эквалайзер** uses system audio capture to analyze five frequency bands. Orbit does not save audio. For Chrome, the visualizer can include sound from other tabs.
- **Clipboard.** Enable history in **Буфер** before copying. Orbit keeps up to 30 items with a combined limit of 32 MB. Plain text can include sensitive information. Turning history off clears Orbit's list and leaves the system clipboard intact.
- **Lock Screen.** **Плеер на экране блокировки** shows track details and controls when you lock your Mac during playback. Turn it off to keep those details off the Lock Screen.
- **Trackpad.** Toggle **Жесты трекпада** to enable or disable two-finger gestures along the left edge for brightness, the right edge for volume, and the bottom edge for playback.

## Update Orbit

Quit Orbit from the menu bar using **Выйти из Orbit**. In the project folder you cloned from GitHub, run the following commands.

```sh
git pull --ff-only
bash build.sh && ./Install.command
```

The installer saves the previous app and prints its backup path in Terminal. If you use the Chrome extension, reload it on `chrome://extensions/` and refresh YouTube Music. If the app moved, repeat the helper registration step with the new app path.

## Development and testing

Run these commands from the project root.

| Command | Purpose |
| --- | --- |
| `bash build.sh` | Build the optimized app at `build/Orbit.app`. |
| `bash build.sh debug` | Build a debug version at `build/debug/Orbit.app`. |
| `bash Tests/run.sh` | Run Swift and JavaScript checks without a graphical session. Requires Node.js. |
| `python3 Tests/bridge_memory.py` | Compare peak memory use of the built helper at 10,000 and 200,000 messages. |
| `build/Orbit.app/Contents/MacOS/Orbit --check` | Run UI checks in a graphical session and save previews under `build/`. |

To test the Chrome extension against the local release build, run `bash Bridge/install.sh` without an argument. This changes Chrome's helper path. Repeat the installed-app registration command when you switch back.

For live playback diagnostics, quit Orbit, start a song, and run `build/Orbit.app/Contents/MacOS/Orbit --live-check`. Add `--preview` to save a screenshot of the player with the current track to `build/player.png`.
