# Sadya Util

One app for Mac and one for iPhone that collect small tech and IT tools. The first tool is a USB-C **Cable Tester**.

Connect a cable between a Mac and an iPhone. The Mac reads what its port reports, times a transfer through the cable, and explains the result. Every value says how it is known: **read**, **measured**, **inferred** or **unknown**.

## What it can and can't tell

- Between a Mac and an iPhone with USB 3, a cable shows as 480 Mb/s, 5 Gb/s or 10 Gb/s. A faster cable shows as "at least 10 Gb/s", because the iPhone stops there.
- Higher speeds and power ratings come only from the chip some cables carry (the e-marker). Many basic cables have none, and macOS doesn't always share its contents.
- An iPhone app can't read cable details itself. The iPhone is the other end of the test and shows the Mac's results.
- A cable with one end loose can't be detected.

## Stay Awake

Keeps an iPhone's screen on while you develop. Turn it on in the iPhone app and leave that screen showing.

- iOS gives this control only to an app that is on the screen. On iPhone Duo, that includes Split View, so it can sit beside the app you're testing. When another app fills the screen, the iPhone locks as usual. For that, set Auto-Lock to Never in the iPhone's Settings, or add the debug-only code shown in the Mac app to the app you're building.
- It starts off every time, and stops after 4 hours unless you choose another limit.
- The screen goes dark after a minute, with small moving text, to protect the display.
- It lets the iPhone lock if it gets hot, or if the battery reaches 20% while unplugged.
- The iPhone stays unlocked while it is on, so anyone nearby can use it.

## Network Toolkit

The same four tools on the Mac and the iPhone:

- **Devices** lists what is on your network, with names and services when a device shares them.
- **Ping** sends ten pings and shows how many came back, and how fast.
- **DNS** shows a name's A, AAAA, CNAME, MX, NS and TXT records, or the name behind an address.
- **Ports** checks whether up to 100 TCP ports on one device are open.

Both apps ask for Local Network access the first time. A device that is asleep or ignores pings can be missing from the list, and hardware (MAC) addresses aren't shown because Apple doesn't let apps read them. iOS lets an app look only for services it names in advance, so the list of types is in `Config/Info.plist` and `BonjourTypes.swift`; a test keeps them the same.

## Safety

- For cables, the Mac app only reads values macOS already publishes. It installs no drivers, needs no administrator rights and changes no settings on the port, charger or cable.
- Speed tests last at most 5 seconds each way and use memory only. Test data is never saved.
- The iPhone app listens for the cable test only while it is open, and nothing on a network can reach it.
- The Network Toolkit sends traffic only after you start a tool, and stops when you leave its screen. A scan covers your own network, at most 1,024 addresses, and doesn't open ports. Results stay on the device and aren't saved.

## Build

Needs a current Xcode and [XcodeGen](https://github.com/yonaskolb/XcodeGen).

```bash
cp Config/Local.example.xcconfig Config/Local.xcconfig   # then add your team id
xcodegen generate
swift test --package-path Packages/SadyaKit
```

## Adding a tool

Add a case to `Utility` in `Packages/SadyaKit/Sources/SadyaCore`, then give it a screen in each app's `UtilityScreen`.
