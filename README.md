<p align="center">
  <img src="Regitela/Assets.xcassets/AppIcon.appiconset/AppIcon.png" width="128" alt="Regitela icon">
</p>

<h1 align="center">Regitela</h1>

<p align="center">
  <b>English</b> | <a href="README_ja.md">日本語</a>
</p>

<p align="center">
  A file explorer and tweak toolbox for iOS, built on the <a href="https://github.com/forcequitOS/worse_query">worse_query</a> sandbox escape.
</p>

Supports iOS 17.0 - 18.7.1, 26.0 - 26.7.2 and 27.0 - 27.2.1. iOS 17/18 and 26.0.x need the kernel Unlock (not on A18, M4 or jailbroken devices).

## Installation

> [!IMPORTANT]
> **Install the IPA with [iLoader](https://github.com/nab138/iloader) or [AltStore Classic](https://altstore.io). Regitela does not work when installed with Sideloadly.**
>
> Regitela needs its App Group entitlement for worse_query. Sideloadly signs the app without it, so every feature fails with "no accessible app group" and "Couldn't get access to the container". iLoader and AltStore Classic keep the App Group when they sign the app.

1. Download `Regitela_<version>.ipa` from the [Releases](../../releases) page.
2. Install it with [iLoader](https://github.com/nab138/iloader) or [AltStore Classic](https://altstore.io).
3. Open Regitela. If the Log tab shows `app group: none`, the App Group was lost while signing. Reinstall with iLoader or AltStore Classic.

## Before You Begin

> [!WARNING]
> **Use Regitela at your own risk.** It edits files that iOS normally keeps out of reach, and a wrong edit can make apps or iOS misbehave. **Back up your device first.** The developers are not responsible for any damage or data loss.

> [!CAUTION]
> Don't enable Supervised Mode on a device that is already managed by MDM.

## Features

- **Supervised Mode**: turn it on or off. Quit the Settings app to apply.
- **Region**: change the region code and sales region in the MobileGestalt cache to a region chosen from a list (US LL/A by default; also JP, CN, HK, TW, KR, GB, DE, FR, CA, AU, SG, IN, VN, AE). Reboot to apply; the change stays after later reboots. The original values are backed up and can be restored.
- **Charge Limit**: add the charge limit option to Settings > Battery > Charging on devices that don't have it. Reboot to apply. Whether charging actually stops at the limit depends on the device.
- **Always On Display**: add Always On Display to Settings > Display & Brightness. Reboot to apply. On a display that can't drop to a low refresh rate, it uses much more battery and can cause burn-in.
- **Tap to Wake**: add Tap to Wake to Settings > Accessibility > Touch on devices that don't have it. Reboot to apply.
- **Call Recording Tone**: replace the tones iOS plays when call recording starts and stops with silence of the same length (iOS 26 and 27 sideloaded, through the hotd0g sandbox escape, or a jailbreak; call recording itself needs iOS 18.1). iOS 27 sideloaded and jailbreak are tested; iOS 26 sideloaded is not tested yet. The silenced tones are locked so iOS can't rebuild them on a restart. The originals are backed up first, every write is read back to check it, and the backup can be restored. Some places require everyone on a call to be told that it is recorded; use this only where that's allowed.
- **Browse**: open App Group and system containers, and the Media and Library folders, directly. Files open in a viewer that fits them (text editor, hex, property list editor, read-only SQLite browser, Mach-O info or Quick Look); the ⋯ menu switches the viewer and shows a file's info. Create new files, import files from the Files app, and delete files. Long-press an item to rename, copy, move, compress or share it, or to extract a zip, tar, gz or deb archive. Folders of apps show the app icon, and a search bar filters the list.
- **Containers**: find the containers of apps, extensions and system services with pathleak. They are listed by app name or bundle ID, and you can open any of them.
- **Restore**: restore an app's data and App Groups from a backup made with IconTweak (choose the app's folder), IconTweak2 (.tar) or Apps Manager (.adbk). Apps inside LiveContainer can be restored too. Quit the app first. The keychain isn't restored, so some apps may ask you to log in again.
- **Advanced**: the original worse_query tools, which work on any path. You can hold a sandbox extension, share a path's contents and list the folders under a path.
- Liquid Glass UI, localized into 17 languages.

## Supported Versions

| Install | iOS | Notes |
|---|---|---|
| IPA (sideload) | 17.0 - 18.7.1 | Unlock first. Not on A10 with iOS 17, A18, M4 or jailbroken devices |
| IPA (sideload) | 26.0 - 26.7.2 | Tweaks after Unlock (26.0.x only). Call Recording Tone and the Media/Library/Containers browse work through hotd0g (not tested on iOS 26 yet); no SystemGroup browse or Restore |
| IPA (sideload) | 27.0 - 27.2.1 | Every feature works |
| IPA (sideload) | 27.3 | Call Recording Tone and the Media/Library/Containers browse only, through hotd0g (not tested). worse_query is patched, so the other features don't work |

> [!NOTE]
> iOS 27.3 beta 2 patches worse_query, so the tweaks, the SystemGroup browse, Containers, Restore and Advanced stop working there. The Call Recording Tone and the Media/Library/Containers browse use hotd0g, which still works up to iOS 27.3 (not tested). Don't update to 27.3 if you want the worse_query features.

## Building

You need [Theos](https://theos.dev) and Xcode 26.

```sh
make package
```

This command creates the IPA and the rootless and roothide .debs in `packages/`.

To add a region to the list, add an entry to `targetRegions` in `Regitela/Region.swift` (ISO country code and RegionCode, for example `JP` and `J`) and rebuild. The sales region (RegionInfo) is changed only under the key the device already has: on iOS 27, adding a key that isn't there makes iOS rebuild the cache at the next boot.

## FAQ

1. **Nothing works, and the Log tab shows "no accessible app group".**
   The app was signed without its App Group, which happens with Sideloadly. Reinstall it with [iLoader](https://github.com/nab138/iloader) or [AltStore Classic](https://altstore.io).
2. **I built it with Xcode and get "Couldn't get access to the container (handle -1)".**
   The App Group was not included when Xcode signed the app. In Signing & Capabilities, add an App Group registered to your team and make sure it is checked, then build again. Any group name works, because Regitela reads it from its entitlements. The Log tab should show `app group: <your group>`.
3. **The tweaks or Browse don't work on iOS 26.**
   On iOS 26, worse_query can't reach the SystemGroup containers. On iOS 26.0.x, Unlock kernel access to use the tweaks. The Call Recording Tone and the Media, Library and Containers browse use hotd0g instead, so they work on iOS 26 without the Unlock (not tested on a sideloaded iOS 26 device yet). The SystemGroup browse still needs iOS 27, or iOS 17/18 after Unlock.
4. **The Containers scan takes a long time.**
   pathleak brute-forces inodes, so the first scan is slow. The results are kept until the app quits.
5. **Some containers show a bundle ID instead of an app name.**
   iOS only gives a sandboxed app the names of some installed apps.
6. **What does the Log tab show?**
   It shows what the app is doing and why something failed. Long-press the text to copy it.

## Credits

- [ichitaso](https://github.com/ichitaso): Regitela
- [forcequit (Taj C)](https://github.com/forcequitOS): [worse_query](https://github.com/forcequitOS/worse_query) and pathleak. Regitela is based on worse_query.
- [Simon Münch (lostfnm)](https://github.com/lostfnm): [hotd0g](https://github.com/lostfnm/hotd0g) (GPL-3.0), the sandbox escape used to reach the call recording tones.
- [LinkPass888](https://github.com/LinkPass888): [AirBeep](https://github.com/LinkPass888/AirBeep) (GPL-3.0), the idea, file list, read-back check and the hotd0g shim Regitela vendored for Call Recording Tone.
- [rooootdev](https://github.com/rooootdev): [blobswap](https://github.com/rooootdev/blobswap) (GPL-3.0), the Photos file provider route Regitela uses to reach Media and Containers on sandboxed iOS.
- [YiHoooong](https://github.com/YiHoooong): [AirliftSilence](https://github.com/YiHoooong/AirliftSilence) (MIT), research on replacing the recording tones.
- [wh1te4ever](https://github.com/wh1te4ever): [darksword-kexploit-fun](https://github.com/wh1te4ever/darksword-kexploit-fun), the kernel read/write route used (with permission) on iOS 17, 18 and 26.0.x.
- [TheRealClarity](https://github.com/TheRealClarity): [ClearSword](https://github.com/TheRealClarity/ClearSword), whose fix for the kernel route is included.
- [opa334](https://github.com/opa334): XPF/ChOma and the kernel r/w technique behind darksword.

## License

Regitela is licensed under [GPL-3.0](LICENSE), the same license as worse_query.
