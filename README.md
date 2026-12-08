<p align="center">
  <img src="assets/Shopping-List.png" alt="Shopping List icon" width="128">
</p>

# Shopping List

Make a shopping list on the PC and take it to the shop on your phone.

![Version](https://img.shields.io/badge/version-v1.02-blue) ![Platform](https://img.shields.io/badge/platform-Windows-0078D6) ![PowerShell](https://img.shields.io/badge/PowerShell-5.1-5391FE) ![Licence](https://img.shields.io/badge/licence-MIT-green) ![Last commit](https://img.shields.io/github/last-commit/jason4bury/Shopping-List)

## ✨ Features

Shopping List is a PowerShell/WPF tool for making shopping lists and getting them onto your phone. Lists are sorted into aisles in the order you walk round the shop. There are no accounts, nothing to pay for, and your lists never go to anyone else's computer.

- **Named lists**: Weekly shop, Aldi, Christmas, as many as you like, with New, Rename and Delete.
- **Aisles in shop order**: Fruit & veg, Bakery, Meat & fish, Dairy & eggs, Chilled, Frozen, Food cupboard, Drinks, Household, Toiletries & health, Baby, Pets and Other. Reorder, rename, add and remove them in Settings.
- **A walk-round for each shop**: add your shops (Tesco, Aldi, the Co-op) in Settings, each with its own aisle order. A shop can call an aisle something else, show two aisles together (*Fridges* for Dairy & eggs and Chilled) and leave out aisles it hasn't got. Pick the shop above a list and the list, the QR code, the phone page and the printout all follow its order, with the shop's name in their heading. Items keep the same aisle everywhere, so you only sort them once.
- **Quick add**: type and press Enter. It knows over 700 everyday UK grocery items, remembers the aisle of everything you add, and suggests items you've had before as you type. Amounts and notes go in the same box: `2 x milk`, `milk x 2`, `bread (wholemeal)`. There's a Clear button beside it.
- **Tick off**: ticked items are crossed out and drop to the bottom of their aisle. Clear ticked, Untick all and Undo (Ctrl+Z).
- **Usual items**: star the things you buy most weeks, then **Add my usuals** in one click. **Add from another list** copies items across.
- **Running count**: *12 items, 3 ticked*.
- **Send to phone**, three ways:
  1. **QR code that opens your list**: scan it with the phone's camera and tap the link. The list opens on a page in the phone's browser, sorted by aisle with big tick boxes, and works anywhere with signal. The list travels inside the link after the `#`, which browsers never send to the web site, so it goes from your screen to your phone and nowhere else. Ticks are kept on the phone, and the page still opens in the shop with no signal. See [docs/list-page.md](docs/list-page.md).
  2. **Phone page on your home Wi-Fi**: scan a QR code and the list opens in the phone's browser with big tick boxes. It keeps a copy on the phone for the shop, and the ticks go back to the PC when you're home. See [docs/phone-page.md](docs/phone-page.md).
  3. **Copy as text** or **Print** (two columns, sorted by aisle, with a box beside each item).
- **QR codes made on your PC**: a built-in encoder, so the list is never sent to a QR web site.
- **Light, dark or the same as Windows**, slim scroll bars, Help (F1) and About.

## 🖼️ Screenshots

![Shopping List main window](docs/screenshots/main-window.png)

## 📋 Requirements

- Windows 10 or 11.
- Windows PowerShell 5.1 (built into Windows) with .NET Framework 4.7.2 or later.
- For the phone page: the phone and PC on the same home Wi-Fi, with the PC's network set to Private. The QR code that opens your list needs the phone to have signal (or Wi-Fi) the first time it opens a list; copy and print need no network.

## 📦 Installation

1. Download `Shopping-List-v1.02.zip` from the [latest release](../../releases/latest) and unzip it wherever you like to keep it.
2. Double-click **Shopping List.cmd** in the unzipped folder. It makes a **Shopping List** shortcut there and in the Start menu, and starts the tool. From then on, use the shortcut, the Start menu or a pinned taskbar button.

Nothing is installed and no Windows settings are changed. The shortcut runs the script with PowerShell's execution policy bypassed for that run only.

**From the repo:** clone it and double-click **Start Shopping List.cmd**.

### Why no exe

Home tools used to ship as PS2EXE exes, and antivirus programs (ESET among them) kept flagging those exes as generic trojans by mistake. A plain script and a shortcut give the same one-click start without the false alarms, and you can read exactly what runs.

### Build a release

Double-click **Build.cmd** in the repo folder. It reads `build.json`, checks every script for syntax errors and that `$script:AppVersion` matches the newest `CHANGELOG.md` entry, runs PSScriptAnalyzer if it's installed, copies the release files into `..\Builds\Shopping List v<version>\`, zips that folder for the GitHub release, refreshes `..\Builds\Shopping List.lnk` (what the Home Launcher starts) and scans the result with ESET's command-line scanner if it's installed.

`tools\Make-Icon.ps1 -Colour '#RRGGBB'` draws the icon in the app's colour (and copies it to the phone list page). It isn't part of the release.

`docs\phone\` is the list page the QR code opens. It's served by GitHub Pages from the `main` branch's `docs` folder, at <https://jason4bury.github.io/Shopping-List/phone/>; it isn't part of the release either.

## 🚀 Usage

1. Start Shopping List (the shortcut, the Start menu, or **Shopping List.cmd**).
2. Pick a list at the top right, or click **New** to make one.
3. Type an item in the box and press **Enter**. The line under the box shows which aisle it'll go in; pick another aisle beside the box if you want.
4. Pick the **Shop** above the list to sort it in the order you walk round that shop. To add shops, pick **Add or change shops...** in that box, or open **Settings**.
5. Click the **star** beside things you buy every week, then next time click **Add my usuals**.
6. Click **Send to phone** and choose:
   - **QR code**: point the phone's camera at it and tap the link. Scan again whenever you change the list on the PC; the new copy replaces the old one on the phone.
   - **Phone page**: click **Start sharing** and scan the code. Keep the page open in the phone's browser; it works in the shop with no signal.
   - **Copy or print**.
7. In the shop, tick things off on the phone. When you're home with Shopping List open and sharing on, the ticks come back to the PC.
8. **Clear ticked** to tidy the list for next time.

Double-click or right-click an item to change its name, amount, note or aisle.

Keyboard: Enter adds; up and down pick a suggestion; Esc closes the suggestions or empties the box; Ctrl+Z undoes the last remove; Ctrl+P prints; F1 opens Help.

**Windows Firewall:** the first time you start sharing, Windows may ask whether Windows PowerShell can use the network. Allow it on **Private networks** only. The page answers only phones and computers on your home network, and only while sharing is on.

## ⚙️ Configuration

**Where settings live:** everything Shopping List stores is in `%APPDATA%\Shopping List\`. It stays on your PC and is never inside the repo or the `Builds\` folder, so rebuilding or updating can't touch it.

- `lists.json`: your lists, their items and the shop each list is sorted for. A copy from the start of each day is kept as `lists.json.bak`.
- `history.json`: items you've typed, their aisles and your usuals (for the suggestions).
- `settings.json`: the look, your aisles, your shops and their aisle orders, the phone page's port, whether sharing starts when the app opens, and where the window was.
- `Shopping List.log`: anything that went wrong.

**Settings** has the look (Light, Dark or the same as Windows, which is the start setting), your shops and their aisles, the phone page's port (3075 to start with) and whether sharing starts when Shopping List opens, and a button to forget the items you've typed (your usuals are kept).

### QR code credit

The QR code encoder follows Project Nayuki's [QR Code generator library](https://www.nayuki.io/page/qr-code-generator-library) (MIT licence), rewritten in C# inside the script. Its notice is in [THIRD-PARTY-NOTICES.md](THIRD-PARTY-NOTICES.md), which ships with every release. QR Code is a registered trademark of DENSO WAVE INCORPORATED.

## 📝 Changelog

See [CHANGELOG.md](CHANGELOG.md).

## 📄 Licence

[MIT](LICENSE). Copyright (c) 2026 Jason Rhodes. The QR code encoder is based on MIT-licensed work by Project Nayuki: see [QR code credit](#qr-code-credit).

Created by Jason Rhodes, built with Claude (Anthropic).
