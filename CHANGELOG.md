# Changelog

All notable changes to this project are documented here. The format follows
[Keep a Changelog](https://keepachangelog.com/en/1.1.0/), with versions numbered
`<major>.<minor>` and a two-digit minor (v1.00, v1.01 ... v1.10) to match the release folder names.

## [Unreleased]

## [1.05] - 2026-12-27

### Changed
- **Help** has a new look, like Download Queue Board's: buttons along the top for each topic (Getting started, Using the list, On your phone, Aisles and shops and More), a big title for the page, headings in the app's colour, and lists with bullets and numbers so the steps are easier to follow. The wording is the same, just grouped into pages.

## [1.04] - 2026-12-26

### Changed
- Tidied the code: the few places where the app deliberately lets a small problem pass (for example when Windows has no light/dark setting to read) now say why. Nothing you see changes.
- The same notes now also cover the little web server that shares the list with your phone. Nothing you see changes.
- Easier-to-see scrollbars in the light look: the scrollbar handle is darker, so it stands out from the page. The dark look is unchanged.

## [1.03] - 2026-12-25

### Changed
- **Help** now names every button: Add the ticked items, One of my usual items, Previous, Copy address, Stop sharing, Show the QR code and Forget them.

## [1.02] - 2026-12-08

### Changed
- The Shop drop-down on the main window is wider, so long shop names show in full.
- The window opens a little bigger (1260 by 880, or the screen if that's smaller) and can't be made quite as small. A size kept from an older version grows to the new size once, staying where it was on the screen.

### Fixed
- The list page on the phone could open an older copy of itself for up to 10 minutes after an update, so a list's shop name didn't show. The page now always asks for the newest copy when there's signal, and reloads itself once if a newer one is out. It still opens in the shop with no signal.

## [1.01] - 2026-12-08

### Added
- The shop's name goes with the list: in Send to phone it's written above the QR code, inside its white frame ("Weekly shop – Tesco", with 1 of 2 and so on on each code of a long list), and the list page on the phone shows it in its heading. It's also in the heading of Copy as text, Print and the Wi-Fi phone page. Lists set to Any shop show just their name.

### Changed
- The Send to phone window is a little taller, so the QR code is bigger.

## [1.00] - 2026-12-08
First release.

### Added
- Named lists with New, Rename and Delete (Delete asks first; there's always at least one list).
- Aisles in shop order (Fruit & veg, Bakery, Meat & fish, Dairy & eggs, Chilled, Frozen, Food cupboard, Drinks, Household, Toiletries & health, Baby, Pets, Other), reordered, renamed, added and removed in Settings.
- Shops, each with its own walk-round: add, rename and remove shops in Settings; each shop has its own aisle order (Move up, Move down, Copy from another shop, Start again), can call an aisle something else, show two aisles together by giving them the same name, and leave out aisles it hasn't got (their items show under Other). Any shop holds every aisle in your usual order.
- A Shop box above the list: each list remembers its shop, and the list, the QR code's list page, the Wi-Fi phone page and Print all follow that shop's order.
- Quick-add box with a Clear button: suggestions from items typed before, the aisle remembered for each item, over 700 everyday UK grocery items known from the start, amounts (2 x milk, milk x 2, 2 milk) and notes in brackets. Adding an item that's already there updates it instead of adding it twice.
- Tick off: ticked items are crossed out and move to the bottom of their aisle. Clear ticked, Untick all, and Undo (Ctrl+Z) for anything taken off.
- Usual items: a star on each item, a Usual items panel, and Add my usuals. Add from another list.
- Edit an item's name, amount, note or aisle by double-clicking or right-clicking it.
- Running count ("12 items, 3 ticked").
- Send to phone: a QR code that opens the list on a page on the phone (docs/phone, on GitHub Pages), sorted by aisle with big tick boxes, working anywhere with signal. The list travels in the link after the # (compressed), so no server ever sees it; ticks are kept on the phone, the page opens offline once it has been opened, and it remembers the last ten lists. A very long list is split into "1 of 2" codes; ticked items are left out unless you say. Copy link too.
- Send to phone, also: a phone page on the home Wi-Fi served by the app (port 3075, changeable), opened by scanning a QR code. The page keeps a copy on the phone for the shop with no signal and sends the ticks back when the phone is home. It answers only the home network, only while sharing is on.
- Copy as text, and Print in two columns sorted by aisle (Ctrl+P).
- QR codes made on the PC by a built-in encoder after Project Nayuki's QR Code generator library (MIT, see THIRD-PARTY-NOTICES.md).
- Lists, typed items and settings kept in %APPDATA%\Shopping List\, saved safely, with a daily lists.json.bak.
- Light, dark or the same as Windows (the start setting), slim scroll bars, Help (F1) and About.
