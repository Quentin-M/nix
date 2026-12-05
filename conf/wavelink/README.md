# Mac audio: Wave Link + Scarlett 6i6 + Hammerspoon

Wave Link mixes app audio and the mic, the Scarlett plays it, and Hammerspoon maps the keyboard
dial. Everything here applies with `make nix`.

| Piece | Repo path | Live path |
|---|---|---|
| Wave Link + Hammerspoon casks | `conf/pkgs/homebrew.nix` | `/Applications` |
| websocat (Hammerspoon → Wave Link) | `src/home.nix` packages | `/etc/profiles/per-user/$USER/bin/websocat` |
| Wave Link config (mixes, routing, effect state) | `conf/wavelink/config.json` | `~/Library/Application Support/com.elgato.WaveLink3/config.json` |
| Sync script | `conf/wavelink/wavelink.sh`, run by `appsync` | `~/.local/bin/appsync` |
| Dial/mute mapping | `conf/hammerspoon/init.lua` | `~/.hammerspoon` (out-of-store symlink) |
| Plugins (Marketplace, not in git) | the table below | `~/Library/Audio/Plug-Ins/Components/` |

## Config sync

`config.json` holds every mix, channel, route and effect setting (plugin state is embedded). It is
a copy, not a symlink: Wave Link rewrites it atomically, a new inode on each save. `make nix` seeds
it on a Mac that has no Wave Link config yet; after that, sync by hand:

- `appsync backup` - copy the live config into the repo, then commit.
- `appsync restore` - quit Wave Link, copy the repo config over the live one, relaunch.

The mic channel is bound to the Scarlett 6i6 (serial 00079550). On a Mac with other hardware,
re-add the mic channel and its effects.

## Hardware

- Scarlett 6i6 **2nd gen** (USB PID `0x8203`), ~50 dB preamp gain. The MV7X (dynamic, no phantom)
  runs near max gain; talk ~5 cm from the grille.
- The Scarlett has **no macOS software volume** (CoreAudio `VolumeScalar` absent), so the macOS
  volume HUD sticks at 100%. That is why the dial goes through Hammerspoon.
- Focusrite Control sets the hardware clock. **Keep it at 48 kHz**: Wave Link's engine is
  48 kHz / 24-bit only.
- Output routing (Focusrite Control): Monitor 1-2 = speakers, Line 3-4 = headphones, both fed from
  Playback 1-2. Wave Link only writes channels 1-2 of the Scarlett.
- macOS output should be **Scarlett 6i6 USB**. The Wave Link mixes are input-only virtual devices;
  Wave Link captures apps through process taps.

## Crackling or slowed-down audio

Check in this order:

1. **Clock mismatch**: Focusrite Control sample rate ≠ 48 kHz. Set it to 48 kHz.
2. **Stale Wave Link app tap**: every rate reads 48000 and it still crackles. Quit Wave Link from
   the menu bar and relaunch. Its log shows `failed to update Computer Audio tap processes` after
   browser audio processes restart.
3. Verify rates with CoreAudio (`kAudioDevicePropertyNominalSampleRate` / `ActualSampleRate`);
   `system_profiler SPAudioDataType` lags behind Focusrite Control changes.

Logs: `~/Library/Logs/WaveLinkMacOS/`.

## Mixes

Each mix is a virtual mic apps can select (`Elgato Wave Link <mix name>`):

- **Scarlett** - what Q hears, out to the Scarlett. Keep the mic low or off.
- **Microphone** - what calls hear. Mic only; Slack/Browser/All audio at 0, or the call app's own
  audio echoes back. Raise Browser only to share Brave audio on purpose.

Browsers cache device names: after renaming a mix, quit Brave fully (⌘Q).

A mix's master level has **no slider in the UI**: the green bars under mix headers and on channel
sliders are signal meters. `wavelink.sh level` reads the main-output mix, `wavelink.sh level 0.9`
sets it.

Wave Link applies the mix level a beat late on a fresh app tap, so a low mix level (e.g. 0.2) with
Focusrite outputs at 0 dB blasts the first ~100 ms of every stream ~5×. Keep the mix near 0.9-1.0
and attenuate on the Scarlett (headphone knob or Focusrite output level).

## Mic chain

On the Scarlett channel, in order. Add the mic to a mix first ("Add microphone to this mix" → Go),
or its effects stay inert.

| # | Effect | Settings |
|---|---|---|
| 1 | MONOCORE (makrofon) | Copy L to both sides. Wave Link reads inputs 1-2 as stereo, so the mic is left-only without it |
| 2 | NBandEQ | B4 Butterworth High Pass 70 Hz · B5 +3 dB 120 Hz w1 · B1 −3 dB 250 Hz w1 · B2 +2 dB 4 kHz w1.5 · B3 High Shelf 10 kHz 0 dB |
| 3 | Elgato Noise Removal | Gate threshold ~50%, release 250 ms. One denoiser only: never stack with SoundIsolation |
| 4 | Elgato Compressor | 3:1, ~−20 dB threshold for 3-6 dB GR, attack 10 ms, release 100 ms, +4 dB make-up |
| 5 | PeakLimiter | Defaults |

Avoid Resonant High Pass (it bumps at the cutoff) and pitch effects for a deeper voice: use the
120 Hz boost and mic proximity. Turn off the call app's noise suppression and auto-gain.

## Plugins

Audio Unit plugins are licensed Marketplace downloads (~255 MB), so they stay out of git.
Install them from Wave Link → Marketplace → Audio effects; `make nix` lists any that are missing.

| Plugin | Vendor | Role |
|---|---|---|
| MONOCORE | makrofon | Input 1 to both ears |
| Elgato Noise Removal | Elgato | Noise removal + gate |
| Elgato Compressor | Elgato | Compressor |
| Elgato Equalizer | Elgato | EQ (spare, NBandEQ is in use) |
| Elgato De-Esser | Elgato | De-esser (spare) |

## Volume keys

`conf/hammerspoon/init.lua` acts only when the default output has no hardware volume (the
Scarlett); elsewhere the keys pass through.

- **Turn** → the mix on Wave Link's main output ±5%, looked up by output, so mix renames are safe.
- **Press (MUTE)** → Scarlett Monitor 1-2 mute through Focusrite Control; headphones keep playing.
  Falls back to the Wave Link mix mute when Focusrite Control is unreachable.

Debug without a GUI: `/Applications/Hammerspoon.app/Contents/Frameworks/hs/hs -c 'return fcState()'`,
`hs -c 'hs.reload()'`, `hs -c 'return hs.console.getConsole():sub(-1500)'`.

**Never attach an eventtap that matches `keyDown` or all events while debugging**: a debug logger
tap once froze every keyboard until Hammerspoon was killed. Every tap callback must `pcall` and
return `false` on error, so input passes through.

## Wave Link API (undocumented)

JSON-RPC 2.0 over a websocket at `ws://127.0.0.1:1884` (the Stream Deck plugin API). The handshake
needs `Origin: streamdeck://`; any other origin hangs.

```sh
echo '{"jsonrpc":"2.0","id":1,"method":"getMixes"}' | websocat -t --origin streamdeck:// ws://127.0.0.1:1884
```

Working: `getApplicationInfo`, `getMixes`, `getChannels`, `getOutputDevices`,
`setMix {id, level 0-1, isMuted}`. `adjustMixVolume` is absent (Method not found): read the level,
then set it. Shortcuts actions exist too (Adjust Mix Volume, Mute Mix...), but `shortcuts run`
lags ~0.3 s. Wave Link has no hotkey settings of its own.

## Focusrite Control Server protocol (undocumented)

TCP `127.0.0.1:49169` (`FocusriteControlServer`, listening on `*:49169`). Frames are
`Length=XXXXXX <xml>`: a 6-digit uppercase hex byte count, one space, no newline.

1. `<client-details hostname="q-hammerspoon" client-key="q-hammerspoon-wl"/>`. The first connect
   needs a **one-time approval** in Focusrite Control (`authorised="true"` in the `<approval>`
   reply). Approval binds to `client-key`: keep it stable.
2. Read `<device-arrival><device id="N" ...>` (N=2 here), then
   `<device-subscribe devid="N" subscribe="true"/>`, required before any `<set>`.
3. `<keep-alive/>` every ~2 s, or the server drops the client.
4. `<set devid="2"><item id="851" value="true"/><item id="861" value="true"/></set>`

6i6 2nd gen item IDs: Monitor Output 1/2 mute `851`/`861`, Line Output 3/4 mute `871`/`881`.
The subscribe reply dumps the full device tree with every id (`<outputs>` section). A muted item
appears as `value="true"`; an unmuted one often does not appear at all.

Prior art: [joschi127/focusrite-tools](https://github.com/joschi127/focusrite-tools),
[raduvarga/Focusrite-Midi-Control](https://github.com/raduvarga/Focusrite-Midi-Control).

## New Mac

1. `make nix`: installs the casks and websocat, links Hammerspoon, seeds `config.json`, lists
   missing plugins.
2. Install the 5 plugins from Wave Link → Marketplace (needs an Elgato login; no CLI or public URLs).
3. Launch Hammerspoon and grant it Accessibility.
4. Approve "q-hammerspoon" in Focusrite Control.
5. On different hardware, re-add the mic channel (the config binds Scarlett serial 00079550).
