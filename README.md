<p align="center"><img src="docs/banner.svg" alt="Hop. See where your internet slows down." width="100%"></p>

<p align="center">
  <img src="docs/badge-macos.svg" alt="macOS 14 or later">
  <img src="docs/badge-swift.svg" alt="Swift, SwiftUI and SceneKit">
  <a href="LICENSE"><img src="docs/badge-license.svg" alt="MIT License"></a>
</p>

When your internet feels slow, is it your Wi-Fi or your provider? Hop measures the delay to your router and the delay to the internet separately, so you can see which one is at fault.

<p align="center"><img src="docs/live.png" alt="Hop's main window, with a 3D route from Mac to router to internet, speed dials and router details" width="860"></p>

## What it does

- **3D route:** turn it, click a stop for details, and watch data move at your real speed. A slow section turns magenta.
- **Speed test:** live download and upload dials, then a plain explanation of what slowed you down.
- **Ultimate test:** about a minute. Adds lost replies, uneven lag, website lookups and both directions at once, then rates video calls, games, 4K streaming and big uploads.
- **Call check:** about 15 seconds. Tells you if a video call will work, and what would spoil it.
- **Usage:** which apps are using your internet right now, and your data this month against a limit you set.
- **Devices:** what's connected to your Wi-Fi, with an alert when something new joins.
- **History:** every test, your trend, your slow hours, and this week against the week before. Exports to CSV.
- **Outages:** when each drop happened, how long it lasted, and whether the router or the internet was down.
- **Provider report:** your last 30 days as text you can copy into a support message.
- **Signal finder:** walk around with your Mac and compare rooms.
- **Menu bar:** live download and upload speed, with a 3D graph when you click it.
- **Desktop panel:** the same live numbers on your desktop, under your windows.
- **Settings:** daily tests, notifications, a weekly summary, a data limit, your plan's speed, and whether Hop keeps running or opens at login.

<p align="center">
  <img src="docs/history.png" alt="The History page with a speed trend and test list" width="600">
  <img src="docs/menu.png" alt="The menu bar panel with live speeds" width="240">
</p>

<p align="center"><img src="docs/usage.png" alt="The Usage page, listing apps by how much internet they use" width="860"></p>

## Set it up

You need a Mac with macOS 14 or later. You don't need the full Xcode.

1. Install Apple's Command Line Tools, if you don't have them:

   ```bash
   xcode-select --install
   ```

2. Get the code:

   ```bash
   git clone https://github.com/Vijayrajdev/hop.git && cd hop
   ```

3. Build Hop and put it in your Applications folder. This also runs its checks:

   ```bash
   ./build.sh install
   ```

4. Open it:

   ```bash
   open /Applications/Hop.app
   ```

5. When macOS asks if Hop can find devices on your local network, click **Allow**. Hop needs this to measure your router.

To update later, quit Hop, run `git pull`, then repeat step 3. Hop has been tested on Apple silicon only. The build script also targets Intel Macs, but that is untested.

## Good to know

- **Data:** a speed test uses about 190 MB on a 50 Mbps line, and the ultimate test about 300 MB. Faster lines use more. Hop shows an estimate first.
- **Hop quits when you close its window.** To keep it in the menu bar, turn on Keep running in the background in Settings.
- **Outages and data use** are recorded only while Hop is open. Data use covers this Mac, not the whole home.
- **Device scans** can miss sleeping devices, and some networks hide devices from each other. Scan only networks you own or may check.
- **Any router works.** Speed, lag, signal, tests and outages don't depend on the brand. Hop shows the router's own name when the router announces one.
- **Detailed specs** such as ports are built in for a few Syrotech models. Choose yours from the label. To add another model, add it to `RouterProfile` in `Sources/Core.swift` and open a pull request.

## Privacy

Hop has no account, server or tracking. Your results stay in `~/Library/Application Support/Hop`.

It pings your router and Cloudflare (`1.1.1.1`) every few seconds. It looks for devices only when you press Scan now, or on a network where you turned on alerts, and the list never leaves your Mac. Speed tests use Apple's servers through `networkQuality`, a tool built into macOS. The ultimate test also looks up six well-known websites with your own DNS.

## If something isn't working

| Problem | Try this |
|---|---|
| The router shows no lag reading | Open System Settings, then Privacy & Security, then Local Network, and turn on Hop |
| Notifications don't appear | Open System Settings, then Notifications, and allow Hop |
| Hop isn't in the menu bar | The menu bar may be full. Quit another menu bar app |

## Theme

Hop uses **Lastlap**, a three-colour theme.

| Navy | Blue | Magenta |
|---|---|---|
| `#01183B` | `#3C7FE5` | `#ED1F7E` |

On macOS 26 or later, the tabs, buttons and stop picker use Apple's Liquid Glass. Older versions show the same layout in solid colours.

## Author and license

<img src="Resources/author.jpg" alt="Vijay Raj CK" width="96" align="left">

Made by **Vijay Raj CK**, a Senior Data Engineer in Chennai, India.<br>
[Portfolio](https://vijayrajck.vercel.app/) · [GitHub](https://github.com/Vijayrajdev) · [LinkedIn](https://www.linkedin.com/in/vijay-raj-02/) · [X](https://x.com/Vijayrjdev)

<br clear="left">

 Free to use, change and share under the [MIT License](LICENSE).
