# The list page (QR code that opens your list)

**Send to phone → QR code** shows a code holding a link to the Shopping List page on GitHub Pages, with the list packed into the link. Scan it with the phone's camera, tap the link, and the list opens in the phone's browser with big tick boxes. It works anywhere with signal: the PC doesn't need to be on, and the phone doesn't need to be on the home Wi-Fi.

The page is `docs/phone/index.html` in this repo, served at <https://jason4bury.github.io/Shopping-List/phone/>.

## How the list gets to the phone

The link looks like `https://jason4bury.github.io/Shopping-List/phone/#z.XZLLbts...`. Everything after the `#` is the list:

1. The app writes the list as a small JSON object: `v` (1), `n` (the list's name), `s` (the aisle headings, in the order of the list's shop) and `i` (one `[heading number, name, amount, note, ticked]` per item).
2. It compresses that with DEFLATE and writes it in base64url (letters, digits, `-` and `_`), after `z.`.
3. The page undoes it with the browser's `DecompressionStream("deflate-raw")`, or with its own small inflater on phones that haven't got one.

**The part after `#` never leaves the phone.** Browsers don't send it to the web server, so GitHub only sees a request for the page itself. The list goes from the QR code on your screen to the page on your phone and nowhere else.

A typical weekly shop of 20 to 30 items fits one QR code. A very long list is split into several codes, each a link to part of the list (*Weekly shop (1 of 2)*).

## On the phone

- **Ticks are kept on the phone** (the browser's local storage), one set per list. Ticked items are crossed out and move to the bottom of their aisle. **Hide ticked** and **Untick all** are at the top.
- **The page remembers the last ten lists.** Scan an updated list and the new copy replaces the old one with the same name. If there's more than one, a box at the top switches between them.
- **No signal in the shop?** Once the page has been opened, a small service worker (`sw.js`) keeps a copy of it on the phone, so the list still opens with no signal.
- **Add to home screen** gives it an icon. Opened that way, it shows the last list you scanned.
- **Light or dark** follows the phone.

Ticks on this page stay on the phone: they don't go back to the PC. For ticks that sync back to the PC, use the [phone page on your home Wi-Fi](phone-page.md) instead.

## What the page doesn't do

No trackers, no cookies, no adverts, no outside scripts or fonts. A Content-Security-Policy in the page stops it loading anything from anywhere else.

## Publishing the page

GitHub Pages must be switched on for the repo: **Settings → Pages → Build and deployment → Deploy from a branch → `main` / `/docs`**. `docs/.nojekyll` makes GitHub serve the files as they are. If the repo or account name ever changes, change `$script:ListPageUrl` near the top of `src/Shopping-List.ps1` to match.
