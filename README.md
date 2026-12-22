# DiveSpeak

DiveSpeak is a floating text-to-speech panel for macOS. Type or paste a reply
to hear it with an installed Mac voice. For English, you can also use Kokoro
Heart, which stays loaded between replies and plays each chunk as the CPU
generates the next one.

## Build and run

Use an Apple silicon Mac running macOS 14 or later, with Xcode or
[Apple’s Command Line Tools](https://developer.apple.com/documentation/xcode/installing-the-command-line-tools)
and the macOS 15.2 SDK or newer. Run all commands from the repository root.

```sh
bash Source/build.sh
open build/DiveSpeak.app
```

The script builds and verifies an ad hoc signed app for local use. Rebuilding
replaces the copy in `build/`. System voices work without Python or Skydive.

## Speak a reply

- Type into **Spoken reply** and press **Return** or click the play icon. Click **Stop** or press **Esc** to interrupt playback.
- Click the chevron or press **⌘E** to expand the panel. **Shift-Return** inserts a new line. **Pin** keeps the panel on top.
- Choose **Auto** for language detection or select a specific voice. Pick a speed from 0.7× to 1.4× and click **Test voice**. DiveSpeak remembers both settings. Changing voices stops playback.
- To ask Skydive to type replies into the panel, open **Instructions**, copy the suggested text and paste it into [Skydive’s custom instructions](https://help.openai.com/en/articles/20001745-using-skydive-on-mac-and-windows). Leave the field empty before asking for a spoken reply.

## Set up Kokoro Heart

This optional setup downloads packages and model files. For a fresh environment,
use [Python 3.12](https://formulae.brew.sh/formula/python@3.12) and
[eSpeak NG](https://formulae.brew.sh/formula/espeak-ng). The first command
installs both with Homebrew. Skip it if you already have them.

```sh
brew install python@3.12 espeak-ng
venv="$HOME/Library/Application Support/DiveSpeak/.venv"
python3.12 -m venv "$venv"
py="$venv/bin/python"
"$py" -m pip install -r requirements-kokoro.txt
"$py" -m spacy download en_core_web_sm
```

To reuse an existing environment with the [required packages](requirements-kokoro.txt)
and [English spaCy pipeline](https://spacy.io/models/en#en_core_web_sm), skip the
fresh setup. Quit DiveSpeak and replace the example path with the absolute path
to your trusted interpreter.

```sh
py="/absolute/path/to/.venv/bin/python"
defaults write local.divespeak.mac KokoroPython -string "$py"
```

This preference overrides the default `~/Library/Application Support/DiveSpeak/.venv/bin/python`.
To restore the default, quit DiveSpeak and run
`defaults delete local.divespeak.mac KokoroPython`. An environment in Documents
may trigger a macOS folder access prompt.

**For either setup**, run these commands in the same Terminal session.

```sh
"$py" -I -B Source/kokoro_worker.py --prepare
"$py" -I -B Source/kokoro_worker.py --check
```

`--prepare` downloads the [pinned Kokoro model](https://huggingface.co/hexgrad/Kokoro-82M/tree/f3ff3571791e39611d31c381e3a41a3af07b4987),
configuration and Heart voice into `~/.cache/huggingface/hub` and checks their
SHA-256 hashes. `--check` generates a short sample offline without playing it.

Reopen DiveSpeak, choose **Kokoro · Heart (US)**, wait for **Ready** and click
**Test voice**. For Chinese text, DiveSpeak reads the entire reply using an
installed Mandarin system voice. If loading fails, expand the panel for details,
rerun `--check` or switch to a Mac voice.

## Auto-read Skydive (experimental)

Auto-read starts off. It needs macOS 15.2 or later, a working Heart setup and
a Skydive reply window that appears in the [macOS window picker](https://developer.apple.com/documentation/screencapturekit/sccontentsharingpicker).
The Skydive overlay tested here exposed no reply text to Accessibility.

1. Use headphones or mute Skydive’s microphone. Disable any custom instruction
   that also types spoken replies into DiveSpeak to avoid duplicate playback.
2. Leave a harmless reply visible. Select **Kokoro · Heart (US)**, wait for
   **Ready**, expand the panel and click **Auto-read Skydive…**.
3. Choose only the Skydive reply overlay in the system picker. DiveSpeak
   checks [window ownership](https://developer.apple.com/documentation/screencapturekit/sccontentfilter/includedwindows)
   before capture. If the overlay is missing, cancel and use manual playback.
   No desktop selection, persistent Screen Recording or Accessibility grant is needed.
4. Wait for **Auto-read on**. The first readable bubble or transparent frame
   sets a silent baseline. Ask for a new short reply and leave it visible for
   several seconds. Click **Stop**, change the selected voice or close the panel
   to end the session and clear pending replies.

DiveSpeak takes at most one still image per second from the chosen window,
with no cursor, child windows or audio. Apple Vision reads one isolated block of
English or Chinese text locally. Images are discarded after recognition. No video
is saved. DiveSpeak keeps up to two waiting replies and eight recent normalized
replies in memory. Manual playback takes priority.

Allow about two to four seconds after the text settles, plus speech generation.
The first Vision request may take longer. Brief, scrolling, very similar or
multi-block replies may be missed. A long pause can cause a partial reading.
The filters can skip dates or codes and cannot guarantee that private text
will be suppressed. Use this only where the visible text is safe to read aloud.

DiveSpeak does not listen to or mute the microphone. Skydive may hear your
speakers. Auto-read stops before a fourth playback within 30 seconds to limit
feedback. Restart it manually after checking your audio setup.

## Checks

These checks use Python 3 and a Mac audio output device. They exercise voice
selection, chunking, interruption and worker recovery with a simulated worker.

```sh
bash Source/build.sh --test
python3 -B Source/test_worker.py
bash Source/build.sh --test-bridge
bash Source/build.sh --test-reader
```

The reader tests use generated in-memory images and simulated events. They
do not open the picker or capture your screen. For a Mandarin check with Heart
selected, play `你好，今天好吗？`, then an English sentence. An installed
mainland Chinese or Taiwan Mandarin voice handles the greeting at the selected
speed. Mixed Han and English replies use that system voice for the whole reply.

For a playback check, start a long reply, stop it midway, switch voices and
play a new reply. Listen for any remaining audio from the first reply.

## Privacy and licensing

DiveSpeak synthesizes speech locally. It saves preferences and keeps reply text
and playback audio in memory. Skydive has its own permissions and data practices.

DiveSpeak’s source uses the [MIT license](LICENSE). Review the
[third-party terms](THIRD_PARTY.md) before packaging dependencies or sharing
recordings of macOS voices.
