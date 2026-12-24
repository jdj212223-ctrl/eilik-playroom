# Eilik Playroom

An easy Mac app for customizing the Eilik desk robot. Pick a face, pick a move, and Eilik does it live over USB.

This is an unofficial fan project. It is not made, approved or supported by Energize Lab, and you use it at your own risk.

## What it does

- **Face:** mix eyes, mouths and extras, with blinking and looking around.
- **Draw:** paint Eilik's screen yourself, or turn a picture into a face.
- **Words:** show a message. Long ones scroll.
- **Moves:** wave, dance, hug and more, or set your own pose.
- **Sound:** play your own songs on the Mac while Eilik dances to the beat, and give each mood a sound effect.
- **Motor music:** Eilik's arms whir the tune of a song, moving faster for high notes and slower for low ones. Simple melodies work best.
- **Games:** play on Eilik's screen with its arms as the controller. Climb away from a monster in *Don't Look Down* (it has a jumpscare), or play *Arm Pong*. The keyboard works too.
- **Moods:** save a face, move and sound together, and play them all as a show.

Everything above is live: it works while Eilik is plugged in and the app is open. Without a robot, the app still shows a preview.

## Download

Get the newest version from [Releases](https://github.com/jdj212223-ctrl/eilik-playroom/releases/latest). You need an Apple silicon Mac with macOS 14 or later. macOS blocks the app the first time, because it isn't signed with a paid Apple developer account. To allow it, go to System Settings > Privacy & Security and choose Open Anyway.

## Build it yourself

You need an Apple silicon Mac with macOS 14 or later, and Xcode or its command line tools.

```bash
git clone https://github.com/jdj212223-ctrl/eilik-playroom.git
```

```bash
./eilik-playroom/build.sh
```

Then open `Eilik Playroom.app` in the `eilik-playroom` folder. Close RobotStudio and EnergizeLab before you connect, because only one app can use Eilik at a time.

## Experimental: Eilik's own speaker

> **Warning:** this part has only been tested on a pretend Eilik. It could leave a real one stuck in update mode, or damage a song or its memory card.

Eilik has no known USB command for playing sound. Its built-in dance songs are WAV files on its memory card, though, so the app can replace one with part of your song. It needs the official EnergizeLab app in Applications, because the original songs are read from there. None of Energize Lab's files are in this repository.

- A safety check comes first. It puts Eilik into update mode, writes nothing, and asks you to switch Eilik off and on.
- The official updater ends by reinstalling the firmware. This app never does, and it has no commands for writing firmware or formatting the card.
- "Put original back" restores the version that came with your EnergizeLab app, which may be older than the one on your Eilik.

## How it stays safe

- It sends one command at a time and waits for the answer, because overlapping commands can crash Eilik.
- Motor positions are kept within careful limits and move in small steps.
- Only the commands it needs exist in the code.
- Prusa printers are skipped when looking for Eilik, since they use similar USB ports.

## Tests

These use a pretend Eilik on a virtual port, never a real one. The second also needs the EnergizeLab app installed.

```bash
python3 test/fake_eilik.py "Eilik Playroom.app/Contents/MacOS/EilikPlayroom"
```

```bash
python3 test/fake_speaker.py "Eilik Playroom.app/Contents/MacOS/EilikPlayroom"
```

This one checks that motor music keeps the notes of a tune, and needs Node:

```bash
node test/tune_test.js
```

## Sound Finder

`python3 sound-finder/finder.py` opens a local page for watching and hearing Eilik's built-in reactions, read from your own EnergizeLab app.

## Thanks

The live USB protocol comes from [PyEilik's protocol notes](https://eiliksdk.com/protocol/) and the community work they build on, including [strognoff/eilik-sdk](https://github.com/strognoff/eilik-sdk).

Built with [Claude Code](https://claude.com/claude-code). MIT licensed; see [LICENSE](LICENSE).
