# WinPod

A Winamp-style MP3 player for a jailbroken iPod touch 2nd generation on iOS 4.2.1,
built on a current Mac. It draws a classic Winamp skin, has a 10-band equalizer with
presets, and a spectrum visualizer.

The story of how it was made: [WinPod: Winamp on a 2008 iPod touch](https://jocodes.com/projects/winpod).

This is a hobby project. It is not affiliated with Winamp, and the repo contains no
Winamp code or assets. The player, the EQ and the visualizer are written from scratch.

## What you need

- An iPod touch 2nd generation (iPod2,1) on iOS 4.2.1, jailbroken, with OpenSSH.
- A Mac with Xcode, `python3` and `ldid`.
- `dyld_shared_cache_armv6` from your own iPod2,1 4.2.1 firmware, at
  `toolchain/ios421/`. The build links against stubs made from it.
- A classic Winamp skin of your own (`.wsz`), unzipped. It is not included.

`docs/build-log.md` has every step: the jailbreak, the firmware, the toolchain and
the problems found on the way.

## Build and install

```
make toolchain   # build ld64 (cctools-port), once
make stubs       # make link stubs from the dyld cache, once
make             # build build/WinPod.app
make test        # EQ, preset and visualizer tests on the Mac
make install     # copy to the iPod over USB SSH (see tools/ssh_config)
```

`make install` expects SSH to the iPod on `localhost:2222`, for example through
`iproxy 2222 22`, with the key named in `tools/ssh_config`.

## On the iPod

- MP3s go in `/var/mobile/Media/WinPod/`.
- The skin's `.bmp` files go in `/var/mobile/Media/WinPod/Skin/`.
- Optional files in the git-ignored `private/` folder are added at build time:
  `private/Icon.png` (57×57 app icon) and `private/demo.mp3` (played once at launch).

## License

MIT. See `LICENSE`. Skins, icons and music you add are under their own terms.
