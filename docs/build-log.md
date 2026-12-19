# WinPod build log

Raw notes for the article. Every step, tool, version and link, in order.

## Device

- iPod touch 2nd generation, model MB531 (16 GB), iPod2,1, board N72AP.
- USB product ID 0x1293.
- Made week 46 of 2008 (serial digits 3–5), so old bootrom. Legacy iOS Kit confirms:
  "This iPod touch 2 is an old bootrom model". Old bootrom = untethered jailbreak.
- Ran iOS 4.2.1 (8C148), the final version for this model.

## Mac

- MacBook, Apple M3, macOS 27.2.1, Xcode 27.3, 8 GB RAM.

## Step 1: read the device

    brew install libimobiledevice
    idevicepair pair
    ideviceinfo

Note: a full backup with `idevicebackup2` failed. macOS's AMPDevicesAgent
(Finder/Music sync) sends a sync-cancel to the iPod. We skipped the backup.

## Step 2: restore with jailbreak

- Tool: Legacy iOS Kit, https://github.com/LukeZGD/Legacy-iOS-Kit (v26.12.32, 63179c3).
- Firmware: https://secure-appldnld.apple.com/iPhone4/061-9855.20101122.Lrft6/iPod2,1_4.2.1_8C148_Restore.ipsw
  (363,553,480 bytes, SHA-1 b9efddc7bb4350c237a8d3846af61bbfc8a2f647). Apple still signs it (Dec 2026).

    ./restore.sh --old-menu

Menu path: 1 Restore/Downgrade → 4 Latest iOS (4.2.1) → 2 Download Target IPSW →
4 Start Restore → Jailbreak Option Y → Memory Option N (8 GB Mac) → Stashing N →
pairing fails, OK → send to recovery Y → DFU helper Y, follow the button countdown.

Took about 15 minutes. Then activation:

    Legacy-iOS-Kit/bin/macos/ideviceactivation activate

Result: iOS 4.2.1, activated, Cydia installed.

## Step 3: toolchain

- Apple clang 21 still compiles ARMv6: `clang -target armv6-apple-ios4.2 -c` gives a
  `Mach-O object arm_v6`.
- Apple ld refuses: "ld: linking for armv6 is no longer supported". `-ld_classic` is gone.
- Homebrew `ld64.lld` 23.1.7 refuses: "missing or unsupported -arch armv6".
- ld64 from https://github.com/tpoechtrager/cctools-port (7c795a0) works. Build:

      cd toolchain/cctools-port/cctools
      ./configure --prefix=$PWD/../../cctools --target=arm-apple-darwin11
      make -j4 && make install

  Result: `arm-apple-darwin11-ld`, ld64-957.1, "configured to support archs: armv6 ...".
  A test link gave `Mach-O executable arm_v6`. No libtapi needed: iOS 5.1-era SDKs
  ship real dylib stubs, not .tbd files.
- SDK: no public GitHub collection goes below iOS 8/9, and those have no ARMv6 libraries.
  The last SDK with ARMv6 is iOS 5.1, inside Xcode 4.4.1 (or 4.3.3), from
  https://developer.apple.com/download/all/ (Apple ID sign-in). We did not use it.

### No old SDK needed

An SDK is headers plus libraries to link against. We got both without an old Xcode:

- **Headers:** the current Xcode iPhoneOS SDK. It still supports 32-bit (watchOS needs
  ILP32), so `clang -target armv6-apple-ios4.2 -isysroot $(xcrun --sdk iphoneos
  --show-sdk-path)` compiles a UIKit + AudioToolbox app to `Mach-O object arm_v6`.
  Use only APIs that exist on iOS 4.
- **Libraries:** from the iPod's own firmware. Legacy iOS Kit leaves
  `iPod2,1_4.2.1_8C148_CustomJ.ipsw`; its root filesystem `038-0014-002.dmg` is
  already decrypted and mounts with `hdiutil attach -readonly`. It holds
  `/System/Library/Caches/com.apple.dyld/dyld_shared_cache_armv6` (167 MB, magic
  `dyld_v1   armv6`).
- Xcode's `dsc_extractor.bundle` rejects this old cache ("code signature directory num
  slots is incorrect"). So `tools/dsc_exports.py` reads the v1 format itself and lists
  each library's install name, versions and exported symbols.
- `tools/make_stubs.py` turns those lists into stub dylibs: right install name and
  versions, symbol names, no code. The linker needs nothing more; on the iPod the real
  libraries load. Trick: ld64 refuses a dylib without libSystem unless an input object
  is named `exit-asm.o`, so the libSystem stub is built that way and the rest link to it.
- `tools/start.s` replaces the old SDK's `crt1.o`: iOS 4 has no LC_MAIN, so the entry
  point reads argc/argv from the stack and calls `main`.
- On iOS 4, `NSObject` and `__CFConstantStringClassReference` are in CoreFoundation,
  so always link it.

Result: a test UIKit app links to `Mach-O executable arm_v6` with LC_UNIXTHREAD and
loads UIKit, Foundation, CoreFoundation, CoreGraphics, AudioToolbox, libSystem and
libobjc from the system paths.

## Step 4: install on the iPod

- Apple's installer over USB (`ideviceinstaller install`) refuses a self-signed app:
  `ApplicationVerificationFailed`. That needs AppSync, which the jailbreak does not add.
- The Legacy iOS Kit jailbreak already includes OpenSSH 6.7 (launchd starts `sshd` on
  demand) and `uicache`. No AFC2. No Cydia packages needed.
- The first SSH connection takes about 10 s while `sshd` makes its host keys.
- SSH over the cable: `iproxy 2222 22` (from libimobiledevice / Legacy iOS Kit), then
  `ssh -F tools/ssh_config ipod`. The config adds `+ssh-rsa`, because OpenSSH 6.7
  predates rsa-sha2.
- Login key, made by the owner (password `alpine` typed once, by hand):

      ssh-keygen -t ed25519 -f ~/.ssh/winpod_ipod -N "" -C winpod
      ssh -F tools/ssh_config -o StrictHostKeyChecking=accept-new -o IdentitiesOnly=no ipod \
        'mkdir -p ~/.ssh && chmod 700 ~/.ssh && cat >> ~/.ssh/authorized_keys && chmod 600 ~/.ssh/authorized_keys' \
        < ~/.ssh/winpod_ipod.pub

- Keep the `alpine` password but make it useless over the network: append
  `PasswordAuthentication no` and `ChallengeResponseAuthentication no` to
  `/etc/ssh/sshd_config`. A password attempt now gets `Permission denied (publickey)`.
- Copy with `scp -O`: the old sftp-server cannot do the path expansion of modern scp
  ("path canonicalization failed").
- Sign with `ldid -S` (placeholder signature; the jailbroken kernel accepts it), copy to
  `/Applications/`, run `su mobile -c uicache`. The icon appears.

**Result: the test app runs on the iPod (2026-12-18).** `make && make install` does it all.

## Step 5: player and equalizer

- Decode: ExtAudioFile converts MP3 to 16-bit stereo at 44.1 kHz. Output: AudioQueue,
  3 buffers of 8192 frames. Audio session category: media playback, so play goes on
  with the screen locked. The iPod 2G has no multitasking: leaving the app stops play.
- EQ (`src/eq.c`, own code): one RBJ peaking biquad per Winamp band (60, 170, 310, 600,
  1k, 3k, 6k, 12k, 14k, 16k Hz), Q 1.2, ±12 dB, plus preamp. A band at 0 dB is skipped.
  Coefficients are recomputed once per buffer after a slider moves.
- Host test: `xcrun clang -O2 -Wall tests/eq_test.c src/eq.c -o build/eq_test && build/eq_test`.
  9 checks pass. Seen red: a copy with b0 broken to `(1+alpha)/a0` failed 5 of the 9.
- Link fix: the double/64-bit int helpers (`___floatdidf`, `___fixdfdi`, `___floatundidf`)
  are in `/usr/lib/libgcc_s.1.dylib` on iOS 4, so the stub list includes it.
- Music: copy MP3 files to `/var/mobile/Media/WinPod` over AFC:
  `afcclient -- put song.mp3 WinPod/song.mp3`. afcclient exits 0 even when a copy fails,
  so check the size on the device after a copy.

### Measured CPU load (2026-12-18)

From `idevicesyslog`: the app logs the share of wall time spent in decode and in EQ each
second.

| Case | Decode | EQ | Total |
|------|--------|----|-------|
| Intro, 56 kbps, 22.05 kHz, EQ off | 3 % | 0 % | 3 % |
| 320 kbps, 44.1 kHz, EQ off | 3–4 % | 0 % | 4 % |
| 320 kbps, 44.1 kHz, all 10 bands moved | 4 % | 12 % | 16 % |

No crash in the log. Dropouts were not checked by ear. About 84 % of the CPU is left for skin drawing.

## Step 6: private Winamp assets

These are kept in the git-ignored `private/` folder and are never committed. The build
uses them only when they are there:

- `private/demo.mp3`: the Winamp intro (`Src/Winamp/demo.mp3` in the Winamp source).
  The build copies it into the app as `intro.mp3`. It plays once at launch and is not in
  the playlist; then the player stops and waits for Play.
- `private/Icon.png`: the Winamp icon (`Src/Winamp/resource/WinampIcon.ico`), converted
  with `sips -s format png`, then `sips -z 57 57`. `UIPrerenderedIcon` turns off the gloss.

- `private/skins/base/`: the 13 classic skin bitmaps from `Src/Winamp/resource/`
  (MAIN.BMP, CBUTTONS.BMP, titlebar.bmp, Eqmain.bmp ...). Copied to the device folder
  `WinPod/Skin/` with `afcclient -- put`.

## Step 7: classic skin

- `src/bmp.c` decodes the skin BMPs: 1/4/8/24/32 bit, RLE8, RLE4. Most base skin files
  are RLE8. Checked with `tools/bmp2png.c`, which compares every pixel with macOS
  ImageIO: all 13 base files match. Two files (text.bmp, BALANCE.BMP) have RLE rows
  shorter than the width; those pixels take palette colour 0, as in ImageIO.
- `src/skin.c` draws the main and EQ windows (275 x 116 each) into an RGBA buffer and
  hit-tests touches. Sprite positions are the classic skin format; the tables are in
  the file. `make preview` draws test states to `build/preview.png` on the Mac.
- On the iPod (`src/WPSkinView.m`) each window is a view whose layer holds the 275 x 116
  frame, scaled by 320/275 with nearest-neighbour filtering. Status bar hidden.
- Controls: transport, position seek, volume, balance (in the sample loop), shuffle,
  repeat, EQ and PL toggles. Eject re-reads the music folder. EQ sliders take the whole
  18 px column as touch area.
- EQ presets (`src/eq_presets.c`): 9 own presets, plus Winamp `.eqf` / `.q1` files from
  `WinPod/EQ/`. The format comes from Winamp's `Eq.cpp`: 31-byte signature, then per
  preset a 257-byte name, 10 band bytes and a preamp byte; byte 0 is +12 dB, 63 is
  -12 dB. `make test` runs 11 checks; a copy with the direction reversed fails 3.
- kbps comes from `kAudioFilePropertyBitRate`. The size-based average counted ID3 tags
  and cover art and showed 322 for a 320 kbps file.
- Debug: if the folder `WinPod/debug` exists, the app writes `main.png` and `eq.png`
  there every 2 s. Copy them back with `scp -O` to see the real device screen.

### Draw cost on the iPod (2026-12-18)

| Version | Idle | Playing | Dragging a slider |
|---------|------|---------|-------------------|
| One CoreGraphics draw per sprite, redraw every 0.25 s | 16–19 % | ~25 % | up to 86 % |
| Pixel copies in C, redraw only on change | 0 % | ~1 % | up to 15 % |

A first version wrote the next frame into the pixels the layer was still showing;
each frame now gets its own copy.

## Step 8: visualizer and saved EQ

- `src/vis.c`: own radix-2 FFT, 512 points, Hann window. 19 bars on log-spaced bands
  from 50 Hz to 16 kHz, 48 dB range (3 dB per pixel). Colours come from the skin's
  `viscolor.txt`. A bar rises at once and falls 1 px per frame; the peak holds 12
  frames. `make test` runs 14 checks.
- The player computes one spectrum per 1024 frames on the audio thread, after EQ and
  balance, into a ring of 64. The screen (20 updates a second) shows the spectrum at the
  frame being played, from `AudioQueueGetCurrentTime`. Cost on the iPod: about 1.5 % CPU.
- The bars looked late. The log showed the queue clock moves about 28 times a second
  (steps of about 36 ms). Between steps the app now counts forward with the host clock,
  at most one buffer ahead. After that, every screen update got a new spectrum.
- EQ on/off, preamp and the 10 bands are saved in NSUserDefaults when they change and
  are loaded at launch.

## Step 9: kiosk mode, research

Goal: the iPod shows only WinPod. iOS stays underneath; a SpringBoard tweak hides it.

What the iPod has (read with `dpkg -l` over SSH):

- `mobilesubstrate` 0.9.7114 and `com.saurik.substrate.safemode` 0.9.6006. If a tweak
  crashes SpringBoard, it restarts in safe mode without tweaks.
- `sshd` is its own launchd daemon (`/Library/LaunchDaemons/com.openssh.sshd.plist`), so
  SSH does not depend on SpringBoard.
- `CydiaSubstrate.h` and the CydiaSubstrate library (armv6/armv7/arm64) are on the device.
  Copied to the git-ignored `toolchain/substrate/` for linking; not ours to publish.

SpringBoard's methods: copied `/System/Library/CoreServices/SpringBoard.app/SpringBoard`
(armv6, not encrypted) to `toolchain/ios421/SpringBoard/`, then
`xcrun otool -oV` and a small parser: 307 classes, 5577 unique methods. The ones the
kiosk needs, with their type strings:

| Method | Type |
| --- | --- |
| `-[SpringBoard applicationDidFinishLaunching:]` | `v12@0:4@8` |
| `-[SpringBoard menuButtonDown:]` / `menuButtonUp:` | `v12@0:4^{__GSEvent=}8` |
| `-[SpringBoard _menuButtonWasHeld]` | `v8@0:4` |
| `-[SpringBoard _accessibilityFrontMostApplication]` | `@8@0:4` |
| `-[SpringBoard setMenuButtonInterceptApp:]` | `v12@0:4@8` |
| `+[SBApplicationController sharedInstance]`, `-applicationWithDisplayIdentifier:` | `@12@0:4@8` |
| `+[SBUIController sharedInstance]`, `-activateApplicationAnimated:` | `v12@0:4@8` |
| `-[SBUIController clickedMenuButton]` | `c8@0:4` |
| `-[SBApplication exitedCommon]` / `exitedAbnormally` | `v8@0:4` |
| `+[SBAwayController sharedAwayController]`, `-isLocked`, `-unlockWithSound:` | `c8@0:4`, `v12@0:4c8` |

Not known yet: whether `activateApplicationAnimated:` works while the lock screen is up
at boot, and whether music keeps playing with the screen locked.

## Step 10: kiosk tweak, boot and relaunch

`kiosk/WinPodKiosk.m`, built with `make kiosk`, installed with `make install-kiosk`.
Hooks swap IMPs with `method_setImplementation`, so the dylib links Foundation,
CoreFoundation (constant strings need `___CFConstantStringClassReference`), libobjc and
libSystem, and not CydiaSubstrate. Substrate only loads it into SpringBoard.

- `-[SpringBoard applicationDidFinishLaunching:]`: opens WinPod 2 s later. If the lock
  screen is up, `unlockWithSound:NO` first.
- `-[SBApplication exitedCommon]`: when WinPod exits, opens it again 2 s later.
- Kill switch: `/var/mobile/Media/WinPod/kiosk-off`, read on every call.

Tested in two stages, with `idevicesyslog -m WinPod` on the Mac (`ps` is not on the iPod):

1. Kill switch present, then `killall SpringBoard`: log shows `WinPodKiosk: loaded, kiosk
   off`, no "not hooked" line, and 9 s later `kiosk-off present, not opening WinPod`.
   Normal home screen.
2. Kill switch removed, respring: `opened WinPod (was locked: 1)` at +8 s. That first
   WinPod was killed with signal 9 after 2 s, probably because it opened while the lock
   screen was going away (not proven). The exit hook opened it again at +13 s and it
   stayed. A Home press quit WinPod; it was back 3 s later.

Unrelated: `MelderPushFix.dylib` (from the Melder package) fails to load in SpringBoard,
"no suitable image found". It did so before this tweak.

## Step 11: Home button controls WinPod

- The tweak hooks `-[SpringBoard menuButtonDown:]` and `menuButtonUp:` (both or neither).
  While WinPod is in front of an unlocked, lit screen, it keeps the press from
  SpringBoard: click = play/pause, double click (within 0.3 s) = next track, hold 5 s =
  `-[SBUIController clickedMenuButton]` to the home screen, and no reopening until WinPod
  is opened from its icon (`-[SBApplication launchSucceeded:]`, type `v12@0:4c8`).
  Locked or dimmed: SpringBoard gets Home as usual, so it still wakes the iPod.
- Tweak to app: Darwin notifications (`notify_post` in SpringBoard,
  `CFNotificationCenterGetDarwinNotifyCenter` in WinPod),
  `com.jocodes.winpod.home.playpause` and `.next`.
- Boot fix: when the lock screen is up, unlock, then open WinPod 1.5 s later. After the
  respring WinPod opened first time, no signal 9.
- Checked on the iPod with the syslog: pause and resume by click, `Home held, leaving
  kiosk mode`, no reopen, `kiosk mode back on` after tapping the icon, then a click
  paused again. Double click was checked by eye; WinPod does not log track changes.

## Licence note

Winamp source (Winamp Collaborative License) forbids sharing modified code or forks.
This repo uses none of it: own equalizer code, and skins are loaded at runtime from
`.wsz` files the user supplies.
