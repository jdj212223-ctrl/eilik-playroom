# Eilik Playroom

**[Website](https://jdj212223-ctrl.github.io/eilik-playroom/)** with a demo you can try without a robot.

An easy Mac app for customizing the Eilik desk robot. Pick a face, pick a move, and Eilik does it live over USB.

This is an unofficial fan project. It is not made, approved or supported by Energize Lab, and you use it at your own risk.

## What it does

- **Face:** mix eyes, mouths and extras, with blinking and looking around.
- **Draw:** paint Eilik's screen yourself, or turn a picture into a face.
- **Words:** show a message. Long ones scroll.
- **Clock:** Eilik shows the real time, with 12 or 24 hours and seconds if you like.
- **Moves:** wave, dance, hug and more, or set your own pose.
- **Sound:** play your own songs on the Mac while Eilik dances to the beat, and give each mood a sound effect.
- **Motor music:** Eilik's arms whir the tune of a song, moving faster for high notes and slower for low ones. Simple melodies work best.
- **Games:** play on Eilik's screen with its arms as the controller. Climb away from a monster in *Don't Look Down* (it has a jumpscare), or play *Arm Pong*, *Star Catcher*, *Balance* and *Quick Draw*. For now, use the keyboard: on a real Eilik the motors still hold the arms.
- **Agents:** Eilik reacts to Minecraft, and AI agents like Claude and Codex can control it.
- **Moods:** save a face, move and sound together, and play them all as a show.

- **Light mode:** for slow Macs. The preview in the app updates less often, and Eilik itself stays as quick as ever.

Everything above is live: it works while Eilik is plugged in and the app is open. Without a robot, the app still shows a preview.

## Download

Get the newest version from [Releases](https://github.com/jdj212223-ctrl/eilik-playroom/releases/latest). You need an Apple silicon Mac with macOS 14 or later. macOS blocks the app the first time, because it isn't signed with a paid Apple developer account. To allow it, go to System Settings > Privacy & Security and choose Open Anyway.

## Minecraft

1. Download `eilik-minecraft-1.8.0.jar` from [Releases](https://github.com/jdj212223-ctrl/eilik-playroom/releases/latest) and put it in your `mods` folder. The same file works on Fabric, Forge and NeoForge.
2. Open Eilik Playroom on the same Mac, connect Eilik, and turn on **Let Minecraft and AI apps control Eilik** in the Agents tab.
3. Play. Eilik reacts when you get hurt, fall, hear a creeper hiss, catch fire, level up, sleep, dive, get hungry, die, or have a monster nearby.

It has softer feelings too. Eilik is relieved when you heal or a monster leaves, says YUM when you eat and PHEW after a close call, worries when you stay underwater, gets spooked deep underground and amazed high up, panics at a crowd of monsters, throws a party at every 10th level, is proud after ten minutes unhurt, and yawns and falls asleep when you stand still.

On a computer with one or two processor cores, the mod looks at the game four times a second instead of ten. To choose yourself, add `-Deilik.light=true` or `-Deilik.light=false` to the game's Java arguments.

Only you need the mod, not the server. It only reads your own game and changes nothing in it.

It is made for Minecraft 1.20.1 and newer. It was started on these versions, but not yet played with in a world: Fabric 1.20.1, 1.21.1, 1.21.4, 1.21.11, 26.1.2 and 26.3; Forge 1.20.1 and 26.3; NeoForge 1.21.1 and 26.1.2. Other versions up to 26.4.1 should work but have not been tried.

## Eilik plays Minecraft

![Eilik's player in Minecraft, with the robot's screen as its face](docs/eilik-player.png)

Your real Eilik gets its own player. Eilik runs itself, the app watches its screen and motors, and the player does the same: when Eilik dances, gets angry or falls asleep on your desk, so does the one in your world. Its face is Eilik's live screen.

1. Put `eilik-player-fabric-1.20.1-1.7.2.jar` and Fabric API in your `mods` folder. This mod is for Fabric 1.20.1 only.
2. Open a world on the same Mac.
3. In Eilik Playroom, connect Eilik and turn on **Let Eilik be itself and play** in the Agents tab.

Eilik's player always joins, walks and shows Eilik's real screen. To make it also dance, sleep or fish when Eilik does, the app has to know Eilik's faces. It reads them from the older EnergizeLab desktop app if you still have it. That app is no longer offered, and RobotStudio and the EnergizeLab USB Updater don't contain them, so you can teach the app instead: under **Teach Eilik's faces**, press an action's button when Eilik starts doing it, and the app watches for 6 seconds and remembers.

There are 13 Eilik blocks, one for each action: Walk, Happy, Angry, Sad, Dance, Sleep, Love, Laugh, Shoot, Fish, Gift, Magic and Friend. Its player is also scared by itself: it runs from monsters, unless Eilik is angry, and flails when it falls. When Eilik does that action near its block, it walks over and uses it, and the block gives a redstone pulse. Only Eilik can use them. Friends who join your world need the mod too.

**Talk to Eilik:** write its name in the Minecraft chat, like `Hi Eilik!`, and it answers in the mood the real robot is in. If [Ollama](https://ollama.com) runs on the Mac that hosts the world, Eilik makes up its own answers with the model `qwen3:4b-instruct` (get it with `ollama pull qwen3:4b-instruct`). Without it, Eilik uses a few ready-made lines. Eilik also remembers its latest adventures in that world, like falls and races. The chat stays on your Mac.

The mod is an MCP server, and Eilik is its only user. It listens on this Mac only and needs a key that the app keeps in your Library folder.

## AI agents

Turn on the same switch in the Agents tab. It also shows these commands with the right path for your Mac.

**Claude Code**

```bash
claude mcp add --scope user eilik -- "/Applications/Eilik Playroom.app/Contents/MacOS/EilikPlayroom" --mcp
```

**Codex**

```bash
codex mcp add eilik -- "/Applications/Eilik Playroom.app/Contents/MacOS/EilikPlayroom" --mcp
```

**Models you download:** with [Ollama](https://ollama.com), run `python3 agents/ollama_eilik.py <model>` with a model that supports tools.

**Anything else** can use MCP with the same command, or plain HTTP:

```bash
curl -X POST http://127.0.0.1:47831/v1/act -H 'Content-Type: application/json' -d '{"eyes":"love","move":"hug","sound":"love","seconds":5}'
```

`GET /v1/status` lists every face, move and sound. The connection is off until you turn it on, only works on the same Mac, and blocks websites. Agents can't change Eilik's software.

## Windows and Linux

There is a second app for Windows and Linux in the `desktop` folder. It shows the same screen as the Mac app and is written in Rust with [Tauri](https://tauri.app). It is new and has only been tested with a pretend Eilik: on a Mac and on Linux in Docker. Nobody has run it on a Windows PC or with a real Eilik yet, so treat it as a first try.

There is no download yet. To build it you need [Rust](https://rustup.rs) and Node. On Linux you also need the libraries listed in `desktop/linux-test.Dockerfile`.

```bash
cd desktop/src-tauri && npx @tauri-apps/cli@2 build
```

That makes an installer for the computer you build on: a setup `.exe` on Windows, a `.deb` and an AppImage on Linux. The "Windows and Linux app" workflow on GitHub builds both when you start it from the Actions tab.

- **Windows:** needs Windows 10 or 11, 64-bit. Eilik shows up as a COM port.
- **Linux:** Eilik shows up as `/dev/ttyACM0`. If the app can't open it, add yourself to the `dialout` group with `sudo usermod -aG dialout $USER`, then log out and in. Music needs the GStreamer plugins for your song's format.
- **Minecraft and AI agents** work the same way, on the same port. For Claude Code and Codex, the Agents tab shows the command with the right path.
- **Not there yet:** "Let Eilik be itself and play" is in the Mac app only, and the computer isn't kept awake while Eilik is connected.

`desktop/test-linux.sh` builds it on Linux in Docker and runs the tests there.

## Build the Mac app yourself

You need an Apple silicon Mac with macOS 14 or later, and Xcode or its command line tools.

```bash
git clone https://github.com/jdj212223-ctrl/eilik-playroom.git
```

```bash
./eilik-playroom/build.sh
```

Then open `Eilik Playroom.app` in the `eilik-playroom` folder. Close RobotStudio and EnergizeLab before you connect, because only one app can use Eilik at a time.

## If Eilik gets stuck

When you connect, the app checks whether Eilik is in update mode, has memory card trouble, or has motors that aren't answering, and tells you what to do. It only asks questions and changes nothing.

### If your Eilik says "ready to update"

Versions 1.2 to 1.4 had an experimental feature for putting songs on Eilik's own speaker. Its safety check left a real Eilik in update mode, and switching it off and on did not help. The feature was removed in 1.4.1.

If this happened to you, keep Eilik plugged in, close every other app that uses it, and run a normal online update in the official EnergizeLab app.

## How it stays safe

- It sends one command at a time and waits for the answer, because overlapping commands can crash Eilik.
- Motor positions are kept within careful limits and move in small steps.
- Only the commands it needs exist in the code.
- Prusa printers are skipped when looking for Eilik, since they use similar USB ports.

## Tests

These use a pretend Eilik on a virtual port, never a real one.

```bash
python3 test/fake_eilik.py "Eilik Playroom.app/Contents/MacOS/EilikPlayroom"
```

This one checks everything agents and Minecraft can do:

```bash
python3 test/agents_test.py "Eilik Playroom.app/Contents/MacOS/EilikPlayroom"
```

This one checks that the app can be taught Eilik's faces:

```bash
python3 test/teach_test.py "Eilik Playroom.app/Contents/MacOS/EilikPlayroom"
```

This one checks that the app recognizes what Eilik does by itself, and needs the older EnergizeLab app:

```bash
python3 test/watch_test.py "Eilik Playroom.app/Contents/MacOS/EilikPlayroom"
```

In `minecraft-player`, `./gradlew runGametest` tests Eilik's player in a real Minecraft server.

`minecraft-mod/build.sh` builds and tests the mod, and needs a JDK, 17 or newer.

This one checks that motor music keeps the notes of a tune, and needs Node:

```bash
node test/tune_test.js
```

This one plays the arm games without a screen, and needs Node:

```bash
node test/games_test.js
```

## Sound Finder

`python3 sound-finder/finder.py` opens a local page for watching and hearing Eilik's built-in reactions, read from your own EnergizeLab app.

## Thanks

The live USB protocol comes from [PyEilik's protocol notes](https://eiliksdk.com/protocol/) and the community work they build on, including [strognoff/eilik-sdk](https://github.com/strognoff/eilik-sdk).

Built with [Claude Code](https://claude.com/claude-code). MIT licensed; see [LICENSE](LICENSE).
