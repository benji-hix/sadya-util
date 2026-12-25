# Sadya Util

One app for Mac and one for iPhone that collect small tech and IT tools. The first tool is a USB-C **Cable Tester**.

Connect a cable between a Mac and an iPhone. The Mac reads what its port reports, times a transfer through the cable, and explains the result. Every value says how it is known: **read**, **measured**, **inferred** or **unknown**.

## What it can and can't tell

- Between a Mac and an iPhone with USB 3, a cable shows as 480 Mb/s, 5 Gb/s or 10 Gb/s. A faster cable shows as "at least 10 Gb/s", because the iPhone stops there.
- Higher speeds and power ratings come only from the chip some cables carry (the e-marker). Many basic cables have none, and macOS doesn't always share its contents.
- An iPhone app can't read cable details itself. The iPhone is the other end of the test and shows the Mac's results.
- A cable with one end loose can't be detected.

## Safety

- The Mac app only reads values macOS already publishes. It installs no drivers, needs no administrator rights and changes no settings on the port, charger or cable.
- Speed tests last at most 5 seconds each way and use memory only. Test data is never saved.
- The iPhone app accepts connections over USB only, not from the network, and only while it is open.

## Build

Needs a current Xcode and [XcodeGen](https://github.com/yonaskolb/XcodeGen).

```bash
cp Config/Local.example.xcconfig Config/Local.xcconfig   # then add your team id
xcodegen generate
swift test --package-path Packages/SadyaKit
```

## Adding a tool

Add a case to `Utility` in `Packages/SadyaKit/Sources/SadyaCore`, then give it a screen in each app's `UtilityScreen`.
