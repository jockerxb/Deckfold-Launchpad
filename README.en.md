<p align="center"><img src="design/banner/banner.png" alt="Deckfold – Launchpad alternative for macOS Tahoe" width="100%"></p>

<p align="center"><a href="README.md">简体中文</a> · <b>English</b></p>

<p align="center">
  <a href="docs/videos/deckfold.mp4?raw=true">
    <img src="docs/videos/deckfold-preview.webp" alt="Deckfold launcher demo" width="100%"><br>
    <sub>▶ Full film in Chinese · 0:48 · 1080p</sub>
  </a>
</p>

<p align="center">
  <a href="https://github.com/jockerxb/Deckfold-Launchpad/releases/latest/download/Deckfold.zip"><img src="design/banner/download.png" alt="Download for macOS" width="320"></a>
</p>
<p align="center">
  <a href="https://github.com/jockerxb/Deckfold-Launchpad/releases/latest"><img src="https://img.shields.io/github/v/release/jockerxb/Deckfold-Launchpad?label=version" alt="version"></a>
  <img src="https://img.shields.io/badge/macOS-14%2B-lightgrey" alt="macOS 14+">
  <img src="https://img.shields.io/badge/Apple%20silicon%20%2B%20Intel-lightgrey" alt="Apple silicon + Intel">
  <img src="https://img.shields.io/github/license/jockerxb/Deckfold-Launchpad" alt="GPL-3.0">
</p>

# Deckfold

**Launchpad is gone in macOS Tahoe (26). Get it back.**

Deckfold is a free, open-source Launchpad replacement: full-screen pages, folders, drag to rearrange — just like before. On first launch it imports your old Launchpad layout, so your icons are right where you left them. Press ⌥Space and start typing to search.

Free and open source · No data collected · macOS 14+

- **Familiar**: 7×5 pages, folders, drag and drop (straight into the Dock or its Trash, too), background matches your wallpaper
- **No setup**: imports your old Launchpad layout on first launch
- **Type to search**: including pinyin and initials for Chinese names
- **Easy to open**: ⌥Space (customizable), the Dock icon, a hot corner, or a four-finger pinch
- **Quiet**: runs in the background, no analytics; connects to GitHub only when you click Check for Updates

> An independent open-source project, not affiliated with Apple.

## Requirements

macOS 14 or later, Apple silicon or Intel.

**Only tested on macOS 27 with Apple silicon.** Other versions and Intel Macs build fine but have not been tested. Reports are welcome.

## FAQ

### Where did Launchpad go in macOS Tahoe?
macOS Tahoe (26) removed Launchpad and replaced it with the Apps list in Spotlight, which has no pages, no folders and no drag to rearrange. Deckfold brings the old Launchpad back.

### How do I get Launchpad back? Can I keep my old layout?
Install Deckfold and open it once. It imports your old Launchpad layout automatically — same pages, same folders, icons in the same places. Works on any Mac upgraded from macOS 15 or earlier.

### How is it different from the Apps view in Tahoe?
Deckfold works like the old Launchpad: full screen, 7×5 pages, folders, drag to rearrange, drag into the Dock. You can also open it with a four-finger pinch (turn it on in Settings first).

### Is it free? Does it collect data?
Free and open source. No data is collected; it connects to GitHub only when you click Check for Updates.

## Install

<p align="center"><img src="design/banner/install.png" alt="How to install" width="100%"></p>

1. **[Download Deckfold.zip](https://github.com/jockerxb/Deckfold-Launchpad/releases/latest/download/Deckfold.zip)** and double-click it to unzip.
2. **Drag `Deckfold.app` into the `Applications` folder.** Don't open it from Downloads: macOS would run it from a temporary location, and it won't show up in the launcher.
3. Open it from `Applications`.

### Allow it to open (first launch only)

Deckfold isn't notarized by Apple yet, so the first time you open it macOS says it can't verify the app.

1. Click **Done** in that dialog. Don't click Move to Trash.
2. Open **System Settings > Privacy & Security** and scroll down to **Security**.
3. Next to “Deckfold was blocked…”, click **Open Anyway**, enter your password, then click **Open Anyway** again.

You only need to do this once. If you're comfortable with Terminal, this does the same thing:

```bash
xattr -dr com.apple.quarantine /Applications/Deckfold.app
```

If you prefer, build it yourself instead.

## Build

You need Xcode or the Command Line Tools. There is no Xcode project; it is a plain Swift package.

```bash
./make-app.sh
```

The app is written to `dist/Deckfold.app`. Use `./make-app.sh --universal` for both architectures.

Run the checks:

```bash
swift run -c release DeckfoldCheck all
```

## Usage

| | |
|---|---|
| ⌥Space | Open / close |
| Type | Search |
| ↩ | Open the selected app |
| Arrow keys | Move the selection |
| ⌘← / ⌘→ | Previous / next page |
| Esc | Clear search → close folder → close |
| Right-click an icon | Show in Finder, remove from or add to the Home Screen, move to Trash, rename a folder |
| “⋯” at the top right | Settings and Quit |

### Four-finger pinch

Turn it on in “⋯ > Settings…”. Then turn off **Apps** in **System Settings > Trackpad > More Gestures**, or the system one opens too.

It uses a private macOS framework (MultitouchSupport) to read touches. It may stop working after a macOS update; nothing else depends on it.

## Your data

Everything stays in `~/Library/Application Support/Deckfold/`:

- `layout.json` – your layout
- `backups/` – automatic backups
- `config.json` – the shortcut, if you changed it

Removing an app from the Home Screen only hides it. **Move to Trash** moves the app to the Trash, the same as Finder; it is only deleted when you empty the Trash. System apps cannot be moved. Apps that belong to an administrator are moved through Finder, which asks for your password; macOS asks once whether Deckfold may control Finder. Background services an app installed are not removed.

## Known limitations

- The wallpaper background relies on undocumented settings for aerial wallpapers. If it cannot find the image, it falls back to a system blur.
- Your layout can only be arranged with the mouse or trackpad.

## License

[GPL-3.0](LICENSE)
