# Contributing to Orbit

## Report a problem

Search [existing issues](https://github.com/zeroche22/Orbit/issues) first. Include your macOS and Orbit versions, Mac model, display setup and steps to reproduce. For playback issues, mention the player, browser and extension versions and whether multiple tabs were playing. Describe what you expected and what happened.

Use sample text or a test track in screenshots. Remove clipboard contents, file paths, account names and unrelated tabs. For security issues, avoid posting private data or exploit details publicly. Use GitHub's private vulnerability reporting option if available.

## Make a change

1. Fork the repository and create a branch from `main`.
2. On an Apple Silicon Mac with macOS 14.2 or later, install Apple's Command Line Tools, Node.js and Python 3.
3. Build with `bash build.sh debug`. Quit any running copy of Orbit before opening `build/debug/Orbit.app`.
4. Keep the change focused. Add a regression test in `Tests/main.swift` for Swift logic or `Tests/transport.js` for browser playback. For UI text, use `tr("English label")` and add matching keys in both language folders under `Resources`.
5. Run the checks below and open a pull request describing what changed and how you tested it.

```sh
bash Tests/run.sh
bash build.sh
python3 Tests/bridge_memory.py
bash package.sh
```

For UI work, run `build/Orbit.app/Contents/MacOS/Orbit --check` in a graphical session and inspect the previews in `build/`. Check both languages and Reduce Motion. For Chrome changes, load the unpacked `Extension` folder and check playback, seeking and tab switching with the bundled helper. Mention any checks you could not run.

## Release process

For maintainers, update both version fields in `Info.plist` and add a matching heading in `CHANGELOG.md`. Update download links and verify the build on main. A pushed version tag such as `v0.9.4` starts the release job. It checks the version and SHA-256 sums before publishing the app and extension archives. Ordinary branch builds and pull requests cannot publish a release through this workflow.
