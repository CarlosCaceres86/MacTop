<p align="center">
  <img src="resources/MacTop.png" alt="" width="112" height="112">
</p>

<h1 align="center">MacTop</h1>

<p align="center"><strong>Restore your desktops and windows when you connect or disconnect a monitor.</strong></p>

<p align="center">Free · Open source · macOS 26.4 or later</p>

<p align="center">
  <strong><a href="#installation">Download MacTop</a></strong>
  ·
  <strong><a href="https://ko-fi.com/zereslab">☕ Support MacTop on Ko-fi</a></strong>
</p>

Unplug your home monitor and macOS may move its desktops to your MacBook. Plug it back in and the monitor may show a single desktop. **MacTop remembers how you work on each display.** It returns the original desktops it can identify, restores their order, and repositions open windows without closing or relaunching your apps.

<p align="center">
  <img src="resources/readme/profile-menu.png" alt="MacTop menu showing a saved profile for a MacBook, a Studio Display, and an LG UltraFine" width="400">
  <img src="resources/readme/restoring-desktops.png" alt="MacTop overlay showing Recovering desktops for the same display setup" width="400">
</p>

<p align="center"><em>MacTop’s menu and restoration overlay with an example display setup.</em></p>

| When you use… | MacTop applies… |
| --- | --- |
| Just your MacBook | The shared **MacBook** profile |
| Your home or office monitor | The layout saved for that setup |
| Two or more external monitors | The layout saved for that exact set of active displays |
| External monitors with the MacBook lid closed | A separate layout for those monitors on their own |

## Installation

You need a MacBook running **macOS 26.4 or later**. Connect external monitors in extended mode. In **System Settings → Desktop & Dock → Mission Control**, turn on **Displays have separate Spaces**. MacTop restores numbered Mission Control desktops. Multi-monitor support is in beta and ready for testing on different MacBook and dock setups.

### Homebrew

```sh
brew install --cask carloscaceres86/mactop/mactop-desk
```

If you installed the same GitHub release manually, add `--adopt` to the install command.

To update a Homebrew installation, run:

```sh
brew update
brew upgrade --cask mactop-desk
```

### Manual download

**[Download MacTop 0.1.16 Beta 1](https://github.com/CarlosCaceres86/MacTop/releases/download/v0.1.16-beta.1/MacTop-0.1.16-universal.zip)** for Apple silicon and Intel Macs. Unzip the download and move `MacTop.app` to **Applications**.

After installing, open MacTop from **Applications**. MacTop appears in the menu bar. Grant **Accessibility** permission when prompted so it can move windows and use Mission Control.

MacTop supports English and Spanish. It uses the language macOS selects for the app, with English as the fallback.

### Build from source

Build the app from source with the Xcode tools and Swift 6.

```sh
git clone https://github.com/CarlosCaceres86/MacTop.git
cd MacTop
./scripts/build-app.sh
```

Open `dist/MacTop.app` or copy it to **Applications**. The local build includes both architectures and uses ad hoc signing.

## Getting started

1. **Save the MacBook profile.** With no external monitor connected, arrange your windows and choose **Save Layout for MacBook…**.
2. **Save a profile for each display setup.** Connect your monitors, arrange the desktops, and choose **Save Layout for [display names]…**. Save a layout with the lid open and another with it closed if you use both setups. Existing single-monitor profiles load automatically for their original setup.
3. **Turn on Automatic Restoration.** You can first try **Restore Now**. With automatic restoration enabled, try the sequence home → MacBook → office → MacBook → home.

When changes are needed, an overlay appears on each display. The highlighted position is the desktop’s destination on the named monitor. MacTop respects **Reduce motion** and dismisses the overlay as soon as restoration finishes. It returns desktops in one Mission Control session when possible, creates missing destinations, and keeps extra desktops.

Automatic restoration waits briefly while you use the mouse or trackpad. If the pointer stays busy for about 12 seconds, MacTop leaves the layout pending. Choose **Restore Now** when ready. If a move fails, a brief **Retry** banner lets you retry the same saved layout. Closing an app can leave its windows pending without triggering a banner.

### Preferences in 0.1.15

Open **More Options → Open at Login** to launch MacTop when you sign in. Approve the login item in System Settings if prompted. **Automatic Restoration** is a separate setting.

For manual ZIP installations, choose **More Options → Check for Updates…** or turn on **Automatically Check for Updates**. You can also enable **Automatically Install Updates**. Both settings start off. With Homebrew, leave them off and use the Homebrew upgrade command above. Builds through 0.1.14 need one manual upgrade to gain the updater.

## Privacy and permissions

MacTop restores layouts locally, without an account or telemetry. It stores profiles in `~/Library/Application Support/MacTop`. They include app, window, monitor, and desktop identifiers, as well as positions. The current capture leaves window titles empty and does not save the contents of your documents.

When you request an update check or enable automatic checks, [Sparkle](https://sparkle-project.org/) contacts GitHub for the signed update feed and downloads releases from GitHub. System profiling is disabled. Layouts and window data stay on your Mac.

Accessibility allows MacTop to move windows from other apps and operate Mission Control. MacTop also uses private macOS interfaces to identify desktops and verify moves. A macOS update may affect restoration.

To remove your profiles, quit MacTop and delete its folder in **Application Support**. Manage the permission in **System Settings → Privacy & Security → Accessibility**.

## Contributing

You can test restoration with your monitor, submit an improvement, or open an issue with steps to reproduce it. Include your macOS version, how many desktops you expected, and what happened. Use fictional or anonymized examples to protect your profile data. [Open an issue](https://github.com/CarlosCaceres86/MacTop/issues/new)

Run the test suite from the repository root.

```sh
swift test
```

The [MVP plan](tasks/plan.md) and [implementation notes](tasks/todo.md) document technical decisions, validation, and release preparation.

## Support MacTop

If MacTop saves you from rearranging your windows, a one-time tip helps me test more monitor setups and keep MacTop working across macOS updates.

[Support MacTop on Ko-fi](https://ko-fi.com/zereslab)

## License

MacTop is distributed under the [MIT license](LICENSE). Code derived from SpacePigeon, yabai, Ferry, and Spaceballs retains its authors' licenses and notices. [SpacePigeon, yabai and Ferry](Vendor/SpacePigeon/README.md) · [Spaceballs](Vendor/Spaceballs/README.md)
