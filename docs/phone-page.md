# The phone page

**Send to phone → Phone page on your home Wi-Fi** shares the list you have open as a small web page, served by Shopping List itself. There's no cloud service, account or app to install: the phone's own web browser is all it needs.

## How it works

1. **Start sharing** opens a listener on the PC (port 3075 unless you change it in Settings).
2. The window shows a QR code of `http://<the PC's address on your network>:<port>/`. Scan it with the phone's camera to open the page.
3. The page shows the list sorted by aisle, with big tick boxes, in the app's colour, light or dark to match the phone.
4. The page keeps a copy of the list in the browser's storage (`localStorage`), so it still works in the shop with no signal. Leave the tab open.
5. Ticks made on the phone are kept on the phone and sent to the PC (`POST /ticks`) when the phone can reach it again: home Wi-Fi, with Shopping List open and sharing on. While it's connected the page checks for changes every 5 seconds, so items added on the PC show up on the phone.

The page has three addresses: `/` (the page), `/list.json` (the list) and `/ticks` (ticks from the phone). Anything else gets a 404.

## What keeps it safe

- **Home network only.** Requests from addresses outside the private ranges (10.x, 172.16-31.x, 192.168.x, link-local, their IPv6 equivalents, and the PC itself) are refused, so even if a router port were opened by mistake, the internet couldn't see the list.
- **Only while sharing is on.** Stop sharing, or close Shopping List, and the listener is gone.
- **Only the list.** The page holds the list's name, items, amounts, notes and aisles. Nothing else on the PC is reachable through it.
- **Checked requests.** The page must be opened by an IP address or `localhost`, not a name (this blocks DNS-rebinding tricks from web pages), request bodies over 64 KB are refused, and nothing is cached.

## Windows Firewall

The first time sharing starts, Windows may ask whether Windows PowerShell can use the network. Allow it on **Private networks** only. If the phone can't open the page:

- Check the phone is on the home Wi-Fi, not mobile data.
- Check the PC's network is set to **Private** in Windows' network settings (on a Public network, Windows blocks it).
- If the port is in use by something else, change it in Settings.

## If the phone forgets the page

Some phone browsers clear a page they haven't shown for a while. If that happens out of the house, the list can't be fetched until you're home. For a long trip, also scan the **QR code that opens your list** (see [list-page.md](list-page.md)): that page keeps the list on the phone and works anywhere.
