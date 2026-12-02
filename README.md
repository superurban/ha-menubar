<p align="center">
  <img src="docs/images/hero.png" alt="HA MenuBar showing Home Assistant values and switches in the macOS menu bar" width="900">
</p>

<p align="center">
  <b>A tiny native macOS app that puts your Home Assistant next to the clock.</b><br>
  Live sensor values, one-click lights and switches. Pure SwiftUI/AppKit, a single source file, no dependencies.
</p>

<p align="center">
  <a href="https://github.com/superurban/ha-menubar/releases/latest/download/HA-MenuBar.zip"><img src="https://img.shields.io/badge/Download-HA%20MenuBar%20for%20macOS-0A7AFF?style=for-the-badge&logo=apple&logoColor=white" alt="Download HA MenuBar for macOS"></a><br>
  <sub>Universal app for macOS 14+ · <a href="#-getting-started">first-launch instructions</a></sub>
</p>

<p align="center">
  <img src="https://img.shields.io/badge/macOS-14%2B-000000?logo=apple" alt="macOS 14+">
  <img src="https://img.shields.io/badge/Swift-SwiftUI-F05138?logo=swift&logoColor=white" alt="Swift">
  <img src="https://img.shields.io/badge/Home%20Assistant-REST%20API-18BCF2?logo=homeassistant&logoColor=white" alt="Home Assistant">
  <img src="https://img.shields.io/badge/languages-5-brightgreen" alt="5 languages">
</p>

## ✨ Features

- 📊 **Sensor values in the menu bar**, with icons matching the device type and optional units
- 💡 **Click to switch**: every light, switch and input boolean gets its own icon (bright = on, dimmed = off)
- 🖱️ **Right-click menu** with all selected entities; pick a sensor to open its history in Home Assistant
- 🧭 **Setup assistant** on first launch
- 🔍 **Entity picker** with search, and drag & drop ordering
- ⏱️ **Refresh interval** from 5 seconds to 1 hour
- 🔐 **Access token stored in the macOS Keychain**
- 🚀 **Launch at login**
- 🌍 **Localized** in English, 简体中文, Español, Français and Deutsch

## 📸 Screenshots

All screenshots use demo data.

<table>
  <tr>
    <td align="center" width="50%"><img src="docs/images/setup.png" alt="Setup assistant"><br><sub>Setup assistant</sub></td>
    <td align="center" width="50%"><img src="docs/images/menu.png" alt="Right-click menu"><br><sub>Right-click menu</sub></td>
  </tr>
  <tr>
    <td align="center"><img src="docs/images/entities.png" alt="Entity picker"><br><sub>Entity picker</sub></td>
    <td align="center"><img src="docs/images/general.png" alt="General settings"><br><sub>General settings</sub></td>
  </tr>
</table>

## 🚀 Getting started

You need macOS 14 or later and a running Home Assistant.

### Download

1. Download **[HA-MenuBar.zip](https://github.com/superurban/ha-menubar/releases/latest/download/HA-MenuBar.zip)** (universal: Apple silicon and Intel). Older versions are listed under [Releases](https://github.com/superurban/ha-menubar/releases).
2. Unzip it and move **HA MenuBar.app** to your Applications folder.
3. The app is not notarized by Apple, so macOS blocks the first launch. Try to open it once, then go to **System Settings → Privacy & Security** and click **Open Anyway**.

### Or build it yourself

You also need the Xcode Command Line Tools (`xcode-select --install`).

```bash
git clone https://github.com/superurban/ha-menubar.git
cd ha-menubar
./build.sh
cp -R "HA MenuBar.app" /Applications/
open "/Applications/HA MenuBar.app"
```

### Set up

1. In Home Assistant open **Profile → Security → Long-lived access tokens** and create a token.
2. Enter your server URL (e.g. `http://homeassistant.local:8123`) and the token in the setup assistant.
3. Choose your entities. Done.

## 🌍 Languages

By default the app follows your macOS language and falls back to English. To pick a different one, open **Settings → General → Language** and restart the app when prompted.

| Deutsch | Español | Français | 简体中文 |
|:---:|:---:|:---:|:---:|
| <img src="docs/images/menu-de.png" alt="German menu"> | <img src="docs/images/menu-es.png" alt="Spanish menu"> | <img src="docs/images/menu-fr.png" alt="French menu"> | <img src="docs/images/menu-zh-Hans.png" alt="Chinese menu"> |

To add a language, copy `Resources/en.lproj`, translate the values, add the code to `CFBundleLocalizations` in `build.sh` and to `AppLanguage.all` in `main.swift`, then rebuild.

## 🔒 Security notes

- The app talks only to the server URL you enter. There is no telemetry.
- The access token is stored in your macOS **Keychain**, not in the app's preferences. A token saved by an earlier version is moved there on first launch.
- **Fallback:** if you deny Keychain access, the token is stored **unencrypted** in the app's preferences. The app warns you, keeps showing a notice in Settings and offers to try the Keychain again.
- Plain `http://` is allowed for local setups. Use `https://` if your connection leaves your local network.
- The app is ad-hoc signed and not notarized. If you prefer not to trust the downloaded binary, build it yourself. Because the signature changes with every rebuild, macOS may ask once to let the new build read the token from the Keychain.

## 🛠️ Project layout

```
main.swift       the whole app
Resources/       translations
build.sh         builds and signs "HA MenuBar.app"
docs/images/     screenshots
```

## 📄 License

[MIT](LICENSE)

---

<sub>HA MenuBar is an independent project and is not affiliated with or endorsed by Home Assistant or the Open Home Foundation.</sub>
