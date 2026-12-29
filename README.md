# Open Comms for X4: Foundations

Talk to Betty, your ship's computer, and to the crew aboard. They know what is going on around the ship, remember you, have their own personality, talk among themselves and answer out loud with the voices of your own game. Free, non-commercial, open source.

- **F11** opens the window: write to the ship, to everyone, or to one person. The gear button has all the settings.
- You can also use the game's own chat window: `Betty, ...`, `marine, ...`, `crew, ...`, or a name.
- Interface in English or Spanish. Other languages: copy `extensions\betty_ai\lang\es.txt` and translate it.

| | |
|---|---|
| ![A crewman answers on the ship's monitor](images/01_crew_on_the_monitor.jpg)<br>A crewman answers on the ship's monitor | ![Asking Betty about the sector](images/02_talk_to_your_ship.jpg)<br>Asking Betty about the sector |
| ![The crew talking among themselves](images/04_crew_chats_on_its_own.jpg)<br>The crew talking among themselves | ![It also works from the outside view](images/05_teladi_crewman_outside_view.jpg)<br>It also works from the outside view |
| ![Betty engaging travel mode](images/06_betty_engages_travel_mode.jpg)<br>Betty engaging travel mode | ![The settings, inside the game](images/07_settings_in_game.jpg)<br>The settings, inside the game |

> To play, get the ready-made .zip from *Releases*. This repository is the source code: it does not include the compiled `llm_bridge.dll` nor the mod's Player2 id (`__P2_CLIENT_ID__` marks its place in `betty_ai.lua`).

## What you need

| | |
|---|---|
| X4: Foundations 9.00 | with *Protected UI Mode* off (in the Extension Settings menu; the game also asks you), because the mod uses a DLL |
| A Player2 account | it is the AI that writes what they say. The first time you talk, your browser opens so you can approve it. The desktop app is not needed |
| A voice (optional) | see below |

## Voices

| | Runs on | Cost | |
|---|---|---|---|
| **Pocket TTS** | processor | free | **recommended for almost everyone**. Clones the game's own voices and leaves the graphics card to the game |
| **OmniVoice** | NVIDIA card | free | for powerful computers (8 GB of video memory or more, as X4 needs its share) |
| **Player2, ElevenLabs, OpenAI or compatible** | online | your account | every character gets a voice of their own |
| **None** | | | only subtitles |

In the settings, *Voice of each character* lets you choose one by one: Betty with her original voice, your pilot with one from ElevenLabs...

**No files from the game come with this mod.** The voices of Betty and the crew, and the movement of their lips, are made on your computer, from the files of your own copy of the game, and they stay there. Please do not share them.

## Install

There are three ways and all give the same result. Choose the one you like:

| | |
|---|---|
| **Launcher** (recommended) | press the buttons and play |
| **`install.bat`** | a text script that does it for you, without the launcher |
| **By hand** | every file is in the download, and [INSTALL.md](INSTALL.md) explains each step |

### With the launcher (recommended, not required)

[`OpenCommsLauncher.exe`](https://github.com/CarlosNahuelcoy/x4-open-comms/releases/latest) is a separate download. It does everything below with buttons, and lets you **hear Betty and the crew, and talk to Betty, without opening the game**. You can delete it afterwards: the mod does not need it to run.

- Finds X4 (the copy that is open, every Steam library, GOG, other drives) and checks its version, *Protected UI Mode*, files that are missing or changed, and other copies of the mod that may clash.
- Installs, updates, repairs or removes the mod. The mod is inside the program: this downloads nothing.
- Finds Pocket TTS or OmniVoice, or installs one on the drive you choose, after checking space, graphics card and each download server.
- *Settings* has everything the gear button has in the game: languages (voice, text and menus are chosen apart), voices and the voice of each character, Betty, crew, keys. If the game is open, it takes the changes in a couple of seconds.
- Tells you when there is a new version. One click: it checks the file, replaces itself, opens again and updates the mod.
- Knows when Vortex installed the mod: it leaves Vortex's files alone and only makes the lip movement, which Vortex cannot do.
- *Help* makes a report without keys, conversations or your Windows user name, and says how the last game went.

It uses no administrator rights, starts nothing with Windows and sends no statistics. It is not signed, so Windows may warn you. The source is in `launcher`; to build it yourself: compile `src\llm_bridge.c`, copy the DLL into `betty_ai`, run `python launcher\pack.py` and `dotnet build launcher -c Release`.

### With install.bat

1. Close X4 and unzip the download anywhere.
2. Run `install.bat`. It finds your game (Steam, GOG or another folder), copies the mod, and **looks for Pocket TTS or OmniVoice already on your computer: if you have one, it uses it as it is and downloads nothing.** Otherwise it asks which one you want.
3. Start X4 and press F11.

It is a script, not an `.exe`: open `installer\install.ps1` with Notepad and read what it does. It asks for no administrator rights and changes nothing in Windows. `install.bat -DetectOnly` only tells you what it finds. `uninstall.bat` removes the mod and asks whether to delete your conversations and settings too.

Windows may warn you because the file comes from the Internet and is not signed (a certificate costs money every year). If you would rather not run it, use the manual way.

### By hand

[INSTALL.md](INSTALL.md) has every step, with the commands ready to copy. In short:

1. Copy the `betty_ai` folder to `<your X4>\extensions\`.
2. With the game closed, run `lips\make_lips.bat` in that folder.
3. In the game, enable the extension, turn *Protected UI Mode* off and restart.
4. Install a voice: Pocket TTS (recommended) or, on a powerful NVIDIA card, OmniVoice. If you already have one, the mod finds it.

## What is inside, and why your antivirus may look twice

X4's interface cannot use the Internet nor play sounds, so the mod has a small DLL, `llm_bridge.dll`. It makes web requests, plays the voices, starts the voice engine hidden (and closes it with the game), reads the key that opens the window (only while X4 is in front) and changes the text of the mod's own subtitles in memory. An unsigned DLL that does those things can cause a false positive.

You do not have to trust it: its whole source code is `src\llm_bridge.c`, one file, and `src\build.bat` builds it with the free Visual Studio Build Tools. The rest of the mod is plain text (Lua, XML, Python).

## Privacy

- What you write, and a description of the situation of your ship, goes to Player2 to get an answer. With online voices, the text they say goes to that service too. Nothing goes anywhere else and the mod has no statistics.
- `session.txt`, in the folder below, has the technical notes of your last game (what loaded, errors). It stays on your computer.
- Conversations, settings and keys are in `%LOCALAPPDATA%\BettyAI`. Your keys are in `player2_session.txt` and `api_keys.txt`: **do not share those two files**. They are never written to the game's log.

## Something is wrong

Start the game with `-logfile open_comms.log` and look for `[BETTY_AI]` in `Documents\Egosoft\X4\<number>\open_comms.log`.

| | |
|---|---|
| F11 does nothing | the mod is not enabled, or *Protected UI Mode* is on |
| No voice | the log says which engine it found. `install.bat -DetectOnly` does too |
| "Pocket TTS cannot clone..." | the Hugging Face part of step 5 in [INSTALL.md](INSTALL.md) |
| The crew's mouths do not move | run `extensions\betty_ai\lips\make_lips.bat` with the game closed |
| OmniVoice is very slow | your card has run out of memory with X4 open: use Pocket TTS |

## Credits and licence

Code: MIT licence (`LICENSE.txt`). Voice engines: [Pocket TTS](https://github.com/kyutai-labs/pocket-tts) by Kyutai (model CC BY 4.0) and [OmniVoice](https://github.com/k2-fsa/OmniVoice) by k2-fsa. Neither comes with the mod. The mod's first name was Betty AI: its folders keep that name so that updates do not lose your conversations. The mod was written with the help of AI, and the dialogue is generated by AI.

<sub>This is an unofficial fan project. It is not affiliated with, endorsed, or supported by Egosoft. Egosoft assumes no technical support or liability (e.g., for corrupted save games). Use at your own risk. All names, trademarks, and content related to X4: Foundations are the property of Egosoft or their respective owners.</sub>
