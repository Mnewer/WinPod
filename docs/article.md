# WinPod: Winamp on a 2008 iPod touch

*Draft. [PHOTO] marks a picture to take. [REPO] is the GitHub link, if the repo goes public.*

I found my old iPod touch in a drawer. Second generation, 16 GB, made in week 46 of 2008. The plan: make it play MP3s with the real Winamp look, the 2.x skin, the EQ and the spectrum bars. It took an hour or two, because I did not build it alone: [Claude Code](https://claude.com/claude-code) did most of the work. More on that [below](#built-with-claude-code).

[PHOTO: the iPod with WinPod playing, visualizer moving]

## The device

- iPod touch 2G, model MB531, `iPod2,1`.
- Made in late 2008, so it has the old bootrom. That means an untethered jailbreak.
- The last iOS it runs is 4.2.1 (8C148). Apple still signs it, in December 2026.

[Legacy iOS Kit](https://github.com/LukeZGD/Legacy-iOS-Kit) did the restore and the jailbreak in one go, in about 15 minutes. It downloads the firmware from Apple, builds a custom IPSW, puts the iPod in DFU mode and counts down the button presses for you. At the end it gives you Cydia and an SSH server.

One snag: a backup with `idevicebackup2` from [libimobiledevice](https://libimobiledevice.org) failed, because macOS's own sync agent cancels it. I skipped the backup. Nothing on it I missed.

## Building for ARMv6 in 2026

The iPod has an ARMv6 CPU. Modern Xcode stopped linking for it a long time ago. This was the real puzzle.

- **The compiler still works.** Apple clang will compile `-target armv6-apple-ios4.2` without complaint.
- **The linker does not.** Apple's `ld` says "linking for armv6 is no longer supported". LLVM's `ld64.lld` refuses the arch too.
- **[cctools-port](https://github.com/tpoechtrager/cctools-port) does.** It is Apple's open-source ld64, ported to build anywhere. Built with `--target=arm-apple-darwin11`, it links ARMv6.

The next problem is the SDK. The last one with ARMv6 libraries is iOS 5.1, inside Xcode 4.4. We did not want to dig that out, and it turns out you do not need it. An SDK is two things:

1. **Headers.** The current iPhoneOS SDK still has them, and they still work for 32-bit. You only have to stay with APIs that existed on iOS 4.
2. **Libraries to link against.** The iPod's own firmware has them. The decrypted root filesystem from the restore holds `dyld_shared_cache_armv6`, every system library in one file. Claude wrote a small Python reader for the old cache format, listed each library's exported symbols, and made stub libraries from that list: right names and versions, no code. The linker is happy, and on the iPod the real libraries load.

Two small things to make it link:
- iOS 4 has no `LC_MAIN`, so a few lines of assembly read `argc` and `argv` from the stack and call `main`.
- 64-bit math helpers live in `libgcc_s` on iOS 4, so that needs a stub too.

Memory management is manual: retain, release and autorelease pools, like it was in 2010.

## Getting it onto the iPod

The normal installer over USB refuses a self-signed app. SSH works fine:

- `iproxy 2222 22` forwards SSH over the cable.
- `ldid -S` gives the app a fake signature, which the jailbroken kernel accepts.
- `scp` to `/Applications`, run `uicache`, and the icon shows up.

The old OpenSSH on the iPod needs `+ssh-rsa` and `scp -O`. I made an SSH key and put it on the iPod, and Claude turned off password login. The root password is still `alpine`, but it is no longer reachable from the network.

`make && make install` does all of it.

## The player

- **Decode:** ExtAudioFile turns MP3 into 16-bit stereo. **Output:** AudioQueue with 3 buffers.
- **EQ:** written for this project, 10 peaking filters at the Winamp band frequencies, ±12 dB, plus preamp.
- **Presets:** 9 built-in ones, and the app reads Winamp `.eqf` files too. The EQ settings are kept between launches.

CPU load, measured from the app's own log:

| Case | CPU |
|------|-----|
| 320 kbps MP3, EQ off | about 4 % |
| 320 kbps MP3, all 10 bands moved | about 16 % |
| Visualizer | about 1.5 % |
| Skin drawing while playing | about 1 % |

## The skin

[PHOTO or screenshot: main window and EQ window]

The classic Winamp skin is a set of BMP files: one sheet for the buttons, one for the digits, one for the title font and so on. The app draws sprites from them into a 275 × 116 pixel window, the original size, then scales it to the 320-pixel screen with nearest-neighbour, so the pixels stay sharp.

The first version drew each sprite with CoreGraphics. That used 16–19 % CPU doing nothing, and up to 86 % while dragging a slider. Now it copies pixels in plain C and redraws only when something changes: 0 % idle, about 1 % playing.

To check the BMP decoder, a small Mac tool compares every pixel with macOS's own image decoder. All 13 skin files match.

## The visualizer

19 bars, like the original. An FFT of the audio after the EQ, on log-spaced bands from 50 Hz to 16 kHz, with falling peaks.

The first version looked a little late. The log showed that the audio clock moves about 28 times a second, so the app now counts forward between clock steps. After that every screen update gets a fresh spectrum, and it looks right.

## Winamp's code and assets

Winamp's source is public under the Winamp Collaborative License, and that licence does not allow sharing modified versions. So WinPod uses none of it. The player, EQ, BMP decoder, skin renderer and visualizer were written for this project, with no Winamp code copied in. The skin files, the icon and the intro ("it really whips...") stay on my machine and are not in the repo. Bring your own skin.

[REPO]

## Built with Claude Code

I want to be clear about who did what, because it is the main reason this took an hour or two and not a weekend of reading 15-year-old forum posts.

**Claude Code** (Claude Opus 5.5, in the Claude desktop app) did the engineering:
- found out why the modern linker refuses ARMv6, and found the way around it
- wrote the cache reader and stub generator, the player, the EQ, the BMP decoder, the skin renderer, the visualizer and the tests
- ran every build, installed over SSH and read the iPod's system log to find what was wrong
- measured the CPU cost on the device before and after each fix, and wrote it all down in a build log

**I** did what needs hands and ears:
- pressed the buttons for DFU mode, typed the root password once and made the SSH key
- played songs on the iPod and said what was off, like "the stereo light stopped working" or "the bars look a bit late"
- picked the songs and pointed Claude at the skin files

Claude also wrote this article, from its build log and my notes. I read it and corrected it.

What impressed me most was not the code. It was that Claude checked its own guesses. When I said the bars looked late, it guessed the audio clock was coarse, added a counter to the log and tested it on the iPod. The guess was wrong, the log said so, and it said so too.

## Links

- [Legacy iOS Kit](https://github.com/LukeZGD/Legacy-iOS-Kit): restore and jailbreak
- [cctools-port](https://github.com/tpoechtrager/cctools-port): ld64 that still links ARMv6
- [Claude Code](https://claude.com/claude-code): wrote the code and this article
- [libimobiledevice](https://libimobiledevice.org): `ideviceinfo`, `iproxy`, `idevicesyslog`
- ldid: fake code signing (the copy that comes with Legacy iOS Kit)
