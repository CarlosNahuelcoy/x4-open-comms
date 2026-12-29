# Installing Open Comms by hand

**The easy way is the [launcher](https://github.com/CarlosNahuelcoy/x4-open-comms/releases/latest):** open it, go down its list pressing the buttons, and play. It checks everything and lets you hear the voices before you start the game.

If you would rather not use it, for whatever reason, you do not lose anything: everything it installs is in this download or comes from the same official pages, and here is every step. Steps 1 to 4 take about five minutes. The voice is step 5.

## 1. Copy the mod

1. Close X4 and unzip the download anywhere.
2. Copy the `betty_ai` folder into the `extensions` folder of your game (create it if it is not there). To find the game in Steam: right click on X4 > *Manage* > *Browse local files*.

Check it: this file has to exist, and not one folder deeper.

```
X4 Foundations\extensions\betty_ai\content.xml
```

*With Vortex:* install the zip there, press *Deploy Mods* and go on with step 2. Do not copy it by hand as well.

## 2. Make the lip movement

With the game closed, double-click `make_lips.bat` in `X4 Foundations\extensions\betty_ai\lips`. It takes a few seconds and downloads nothing: it makes the movement from the files of your own game. If you skip it, everything else works, but the crew talk with their mouths still.

## 3. Let the game load it

1. Start X4 and open the *Extensions* menu: **Open Comms** has to be enabled.
2. In the extension settings, turn **Protected UI Mode** off. With it on, the game does not let any mod use a DLL, and this one needs its own.
3. Restart the game.

## 4. Connect the AI

An AI writes what they say, and you choose which one.

**Player2 (recommended to start).** Load your game, press **F11** and write something to Betty. The first time, your browser opens so that you can approve the mod; if you have no account, you can make one for free at https://player2.game. It has free models that are enough to try the mod, and free credits every day. Its desktop app is not needed.

**Another one.** F11, gear button, *Artificial intelligence*: Gemini, OpenAI, OpenRouter, Groq, DeepSeek, Ollama or LM Studio on your computer, or any other compatible with OpenAI. *Get a key* opens the right page; copy the key, paste it and that is all.

She already answers in text. What is missing is the voice.

## 5. Choose a voice

| | For whom | Needs |
|---|---|---|
| **Pocket TTS** | **recommended for almost everyone** | any recent processor, 3 GB free on the disk (it ends up using about half). The graphics card stays free for the game |
| **OmniVoice** | only for powerful computers | an NVIDIA card with 8 GB of video memory or more (6 GB is the very minimum, and tight: X4 uses the same card), 14 GB of disk, a 6.5 GB download |
| Player2, ElevenLabs, OpenAI or compatible | those who prefer online voices | nothing to install: F11, gear button, *Voices*. They use your own account and may cost money |
| No voice | | nothing: F11, gear button, *Voices*, *No voice (subtitles only)* |

Pocket and OmniVoice are free and clone the voices of your own game on your computer. **If you already have one of them, skip to "Check it": the mod looks for it by itself.** You only need one.

### Before you start (Pocket and OmniVoice)

1. Install **Python 3.11** (64-bit) from https://www.python.org/downloads/release/python-3119/ ("Windows installer (64-bit)", at the bottom of the page). It does not matter if you have other versions.
2. Open the folder where you unzipped the download, click on its address bar, type `cmd` and press Enter. A black window opens. **It has to be this one and not PowerShell**, or the commands below will not work.
3. Copy the commands one by one and wait for each to finish.

### Pocket TTS (recommended)

```
py -3.11 -m venv "%LOCALAPPDATA%\BettyAI\pocket\venv"
"%LOCALAPPDATA%\BettyAI\pocket\venv\Scripts\python.exe" -m pip install pip==26.2.2
"%LOCALAPPDATA%\BettyAI\pocket\venv\Scripts\python.exe" -m pip install torch==2.15.0 --index-url https://download.pytorch.org/whl/cpu
"%LOCALAPPDATA%\BettyAI\pocket\venv\Scripts\python.exe" -m pip install -r installer\pocket.txt
```

So that it can **clone the game's voices**, its makers ask for a free Hugging Face account:

1. Accept the terms at https://huggingface.co/kyutai/pocket-tts
2. Create a token of type *Read* at https://huggingface.co/settings/tokens
3. Run this and paste the token when it asks (nothing shows while you paste; press Enter):

```
"%LOCALAPPDATA%\BettyAI\pocket\venv\Scripts\python.exe" -c "from huggingface_hub import login; login()"
```

Without this part Pocket works all the same, but with its own voices instead of Betty's.

### OmniVoice (powerful NVIDIA card)

It needs no account. Update your NVIDIA driver first.

```
py -3.11 -m venv "%LOCALAPPDATA%\BettyAI\omnivoice\venv"
"%LOCALAPPDATA%\BettyAI\omnivoice\venv\Scripts\python.exe" -m pip install pip==26.2.2
"%LOCALAPPDATA%\BettyAI\omnivoice\venv\Scripts\python.exe" -m pip install torch==2.8.0 torchaudio==2.8.0 --index-url https://download.pytorch.org/whl/cu128
"%LOCALAPPDATA%\BettyAI\omnivoice\venv\Scripts\python.exe" -m pip install -r installer\omnivoice.txt
```

Then, in the game: F11, gear button, *Clone them with*, *OmniVoice*. If it is slow while you play, your card has run out of memory: go back to Pocket.

### Check it

Start X4, load your game and talk to Betty with F11. **The first time takes a few minutes**, because it downloads the voice model; afterwards, a few seconds.

If a message says `DLL load failed`, your Windows lacks a Microsoft component: install https://aka.ms/vs/17/release/vc_redist.x64.exe and try again.

If you already had Pocket or OmniVoice and the log says `too few usable lines`, it has nothing to read the game's audio with. Add it: `"<your python.exe>" -m pip install av`

If the mod does not find your Pocket or OmniVoice, tell it where its `python.exe` is. Create or open `%LOCALAPPDATA%\BettyAI\settings.txt` with Notepad and add the line you need, with your own path:

```
python = D:\MyVoices\Pocket\venv\Scripts\python.exe
omnivoice_python = D:\MyVoices\OmniVoice\venv\Scripts\python.exe
```

## Update

Close X4, replace `extensions\betty_ai` with the new one and repeat step 2. Your conversations, settings and voices are kept in another folder.

## Remove

Delete `extensions\betty_ai`. To delete also conversations, settings, keys and the voices installed in step 5, delete `%LOCALAPPDATA%\BettyAI`. A voice installed by the launcher on another drive is in its `OpenCommsVoice` folder. With step 5 done by hand, the voice models are in `%USERPROFILE%\.cache\huggingface`, which other programs may share.

## In between: install.bat

If you do not want the launcher but do not want to type commands either, `install.bat` does steps 1, 2 and 5 on its own. It is a text script that you can read first (`installer\install.ps1`).

If something fails, look at "Something is wrong" in `README.md`.
