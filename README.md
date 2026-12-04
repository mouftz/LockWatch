# LockWatch

A tiny macOS menu bar app that pings your phone when someone tries to use your Mac while it's locked, with a webcam photo of them. If your Mac goes missing, switch on **Lost mode** from your phone and every alert also includes its precise location.

- 🔑 **Wrong password** at the lock screen
- ⌨️ **Keyboard / trackpad touched**, or the **lid opened**
- 🔌 **Charger unplugged**
- 📸 **Webcam photo** attached to the alert
- 📍 **Lost mode**: location and map link in every alert, alert on unlock, toggled from your phone

Alerts go to two free phone apps (you can use either or both):

| | [ntfy](https://ntfy.sh) | [Bark](https://github.com/Finb/Bark) |
|---|---|---|
| Phones | iPhone, Android | iPhone only |
| Photo in the alert | ✅ | ❌ |
| "Mark as lost" / "Open map" buttons | ✅ | tap opens map |
| Rings through silent mode | Android only | ✅ critical alert, rings ~30 s |

## Install

Requires macOS 13 or later. You don't need Xcode, only Apple's free command line tools:

```bash
xcode-select --install        # skip if you already have them
git clone https://github.com/mouftz/LockWatch.git
cd LockWatch
./install.sh
```

This builds the app from source, copies it to `/Applications`, and opens it. A 🔒 icon appears in your menu bar.

When it first opens:
1. **Allow Camera and Location.** Do this now: you can't answer a permission prompt once the Mac is locked or gone.
2. LockWatch adds itself to **Login Items** so it starts with your Mac (you can switch this off in Settings).

## Set up your phone

**ntfy** (recommended, sends the photo):
1. Install ntfy ([iPhone](https://apps.apple.com/app/ntfy/id1625396347) / [Android](https://play.google.com/store/apps/details?id=io.heckel.ntfy)).
2. In LockWatch **Settings**, click **Copy** next to *Topic*.
3. In the ntfy app tap **+**, paste the topic, keep the default server, tap **Subscribe**.

> The topic works like a password: anyone who knows it can read your alerts. Don't share it.

**Bark** (optional, iPhone, a loud alert that rings through silent mode):
1. Install [Bark](https://apps.apple.com/app/bark-customed-notifications/id1403753865), open it, and allow notifications, including Critical Alerts.
2. Copy your key from the URL it shows (`https://api.day.app/YOUR_KEY/…`).
3. Paste it into **Device key** in LockWatch Settings.

Then click **Send Test Alert**.

## Using it

Lock your Mac (⌃⌘Q) as usual. LockWatch watches only while the screen is locked.

The menu bar icon gives you:
- **Watch While Locked**: on/off
- **Pause**: for 15 min / 1 h / 4 h
- **Lost Mode**
- **Send Test Alert**, **Settings…**, **Open Photos Folder**, **Open Log**

### Timing (Settings → Timing)

| Setting | Default | What it does |
|---|---|---|
| Start watching after locking | 5 s | Ignores your own keypresses right after you lock |
| Touch / lid / charger alert | Instant | Unlock within this time to cancel the alert |
| Wrong password alert | 2 s | Unlock within this time to cancel (forgives typos) |
| Minimum time between alerts | 60 s | Stops a flood of alerts |

Instant alerts can't be cancelled, so you'll get one every time you touch your own locked Mac. Set a few seconds of delay if that's annoying: if you unlock with Touch ID inside that window, nothing is sent.

### Lost mode

Turn it on from:
- the **Mark as lost** button on any ntfy alert, or
- the menu bar, or
- by sending the word `lost` to your **control topic** (shown in Settings). For example, open `https://ntfy.sh/<your-topic>-control` in a browser and publish `lost`, or use an iOS Shortcut with *Get contents of URL* → POST, body `lost`.

While lost:
- Every alert includes coordinates, accuracy, the nearest address and a map link
- Unlocking the Mac also sends an alert
- It keeps watching even if you'd switched watching off or paused it

The Mac checks the control topic every ~20 seconds whenever it's online, and catches up on commands sent while it was asleep (ntfy keeps them ~12 h). Turn Lost mode off with the **Found it** button, the menu, or by sending `found`.

## Limits — read these

- **A sleeping Mac can't do anything.** With the lid closed it sleeps, and LockWatch can't see or send anything until it wakes. Opening the lid wakes it and triggers an alert. To keep it awake while you step away: `sudo pmset -a disablesleep 1` (turn it back with `0`).
- **No internet, no alert.** It retries for about a minute after waking.
- **Wrong-password detection** reads your account's failed-login counter. It works for the lock screen password; Touch ID failures aren't counted (but touching the Mac still is).
- **The camera light** turns on briefly whenever a photo is taken, including when it's you.
- **Photos** are saved in `~/Library/Application Support/LockWatch/photos`. Copies sent through ntfy.sh stay on their server for a few hours.
- **Location** uses macOS Location Services (Wi-Fi based, usually within tens of metres). Location Services must be on.
- **Rebuilding** the app (e.g. after `git pull && ./install.sh`) makes macOS ask for Camera/Location permission again, because the app isn't signed with a paid Apple Developer certificate.

## Files

| What | Where |
|---|---|
| Settings (incl. your keys) | `~/Library/Application Support/LockWatch/config.json` |
| Photos | `~/Library/Application Support/LockWatch/photos/` |
| Log | `~/Library/Logs/LockWatch.log` |

## Uninstall

```bash
./uninstall.sh            # keeps settings and photos
./uninstall.sh --purge    # removes everything
```

## How it works

Everything is in `Sources/`, about 1,200 lines of Swift with no third-party dependencies:

- `Watcher.swift`: lock state (`com.apple.screenIsLocked`), input via `HIDIdleTime`, wrong passwords via Open Directory `failedLoginCount`, charger via IOKit power notifications
- `Camera.swift`: AVFoundation photo
- `Locator.swift`: CoreLocation fix + reverse geocode
- `Notifier.swift`: Bark (`POST /push`) and ntfy (`PUT` with the photo, `Actions` header for buttons)
- `RemoteControl.swift`: polls `<topic>-control` for `lost` / `found`
- `AppModel.swift`, `Views.swift`: menu bar + Settings (SwiftUI)

It makes no network requests except to the Bark/ntfy servers you configure.

## Disclaimer

For protecting **your own** Mac. Taking photos of people may be regulated where you live; you're responsible for using it legally.

## License

MIT
