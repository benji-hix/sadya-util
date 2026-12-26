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

## NFC Tags

Puts a note on an NFC tag, so you can stick it on a cable or device and scan it later. iPhone only, because Macs have no NFC reader.

- A cable's tag holds its name, result, how the result is known, and the test date. If that cable's saved result is on the iPhone, the scan links to all of it.
- Scan from inside the app. iOS opens an app from a tap alone only through a web link on a domain the developer controls, which this app doesn't use.
- Before replacing anything already on a tag, it shows what is there and asks. After writing, it reads the tag back to check.
- It never locks a tag, because that can't be undone.
- Tags aren't private. Anyone with a phone can read one.

## Safety

- The Mac app only reads values macOS already publishes. It installs no drivers, needs no administrator rights and changes no settings on the port, charger or cable.
- Speed tests last at most 5 seconds each way and use memory only. Test data is never saved.
- The iPhone app listens only while it is open, and nothing on a network can reach it.

## Build

The iPhone app uses NFC Tag Reading, which needs a paid Apple developer account with that capability turned on for the app's ID.

Needs a current Xcode and [XcodeGen](https://github.com/yonaskolb/XcodeGen).

```bash
cp Config/Local.example.xcconfig Config/Local.xcconfig   # then add your team id
xcodegen generate
swift test --package-path Packages/SadyaKit
```

## Adding a tool

Add a case to `Utility` in `Packages/SadyaKit/Sources/SadyaCore`, then give it a screen in each app's `UtilityScreen`. A tool for one platform only goes inside `#if os(...)`, as NFC Tags does.
