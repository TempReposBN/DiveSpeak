# DiveSpeak

<img src="docs/images/orb.png" width="232" alt="The floating DiveSpeak orb at rest, preparing a reply and speaking">

DiveSpeak reads text aloud on your Mac. A small draggable orb sits near the edge of the screen. It grows as speech starts, moves with the voice and settles back when the reply ends. Click once to stop.

Use it with [Skydive](#using-divespeak-with-skydive) or click the idle orb to type or paste a reply. Right-click for voice settings and a multiline editor.

DiveSpeak works with the voices already on your Mac. For local English and Mandarin speech, you can add [Kokoro](#local-kokoro-voices). Heart and Xiaoxiao share one CPU model that stays in memory between replies. Playback starts as soon as the first chunk is ready.

[Build and run](#build-and-run) · [Controls](#controls) · [Kokoro setup](#local-kokoro-voices) · [Skydive](#using-divespeak-with-skydive) · [Troubleshooting](#troubleshooting) · [Tests](#tests)

## Build and run

Use an Apple silicon Mac running macOS 14 or later. You need Xcode or [Apple’s Command Line Tools](https://developer.apple.com/documentation/xcode/installing-the-command-line-tools) with the macOS 15.2 SDK or newer. System voices work without Python, a model download or a Skydive account.

```sh
git clone https://github.com/TempReposBN/DiveSpeak.git
cd DiveSpeak
bash Source/build.sh
open build/DiveSpeak.app
```

The script creates and verifies an ad hoc signed app in `build/`. Rebuilding replaces that copy. Quit the running app before opening a new build. Run the remaining commands from the repository root.

Click the orb, type **See you at six.** and press **Return**. The field folds away as the reply starts. Press **⌘L** during playback to follow the highlighted words or type a new reply.

<img src="docs/images/compact.png" width="384" alt="Quick entry with a sentence ready to play">

## Controls

| To | Use |
| --- | --- |
| Move DiveSpeak | Drag the orb, even during playback |
| Open quick entry | Click the idle orb or press **⌘L** in DiveSpeak |
| Play or replace the current reply | **Return** |
| Stop speech and end any Auto-read session | Click the active orb or press **Esc** in DiveSpeak |
| Open voice settings and the multiline editor | Right-click or Control-click the orb, or press **⌘E** |
| Add a line in the expanded editor | **Shift-Return** |
| Return to the orb with a draft | Press **Esc** when idle or use the settings panel’s up chevron |
| Keep the orb above other windows | **Pin** in settings |

A white arc means the voice is getting ready. During playback, the orb follows Kokoro’s audio level or the word timing from macOS voices. It uses no microphone. With Reduce Motion enabled, the orb changes size without pulsing. A green dot means Auto-read is active, including between replies.

<p>
  <img src="docs/images/playing.png" width="384" alt="DiveSpeak reading See you at six, with six highlighted and the Stop button active">
  <img src="docs/images/mandarin.png" width="384" alt="Mandarin playback in dark mode with 今天 highlighted">
</p>

<img src="docs/images/expanded.png" width="440" alt="Expanded DiveSpeak panel showing a bilingual draft, Heart and Xiaoxiao, speed at 1.3×, Test voice, Pin, Instructions and Auto-read">

Choose **Auto** for language detection or pick an installed Mac voice. DiveSpeak remembers the voice and speed (0.7× to 1.4×). Changing voices stops playback. Hover over the orb or expanded status for the current voice and playback details.

## Local Kokoro voices

### English with Heart

For a fresh setup, use Python 3.12 and eSpeak NG. If you already have both, skip the Homebrew command. The following commands create an isolated environment in Application Support, install [the Python dependencies](requirements-kokoro.txt) and download the English spaCy data.

```sh
brew install python@3.12 espeak-ng
venv="$HOME/Library/Application Support/DiveSpeak/.venv"
python3.12 -m venv "$venv"
py="$venv/bin/python"
"$py" -m pip install -r requirements-kokoro.txt
"$py" -m spacy download en_core_web_sm
```

<details>
<summary>Use an existing Kokoro environment instead</summary>

Quit DiveSpeak. Use a trusted environment with the required packages and `en_core_web_sm`. Replace the example path below.

```sh
venv="/absolute/path/to/.venv"
py="$venv/bin/python"
defaults write local.divespeak.mac KokoroPython -string "$py"
```

To return to the default interpreter, quit DiveSpeak and run `defaults delete local.divespeak.mac KokoroPython`.

</details>

For either setup, continue in the same Terminal session.

```sh
"$py" -I -B Source/kokoro_worker.py --prepare
"$py" -I -B Source/kokoro_worker.py --check
```

The first command downloads the [pinned model, configuration and Heart voice](https://huggingface.co/hexgrad/Kokoro-82M/tree/f3ff3571791e39611d31c381e3a41a3af07b4987) to `~/.cache/huggingface/hub` and verifies their SHA-256 hashes. The second generates a short sample offline without playing or saving it.

Open DiveSpeak, choose **Kokoro · Heart (US)** and wait for **Ready**. Click **Test voice** to hear Heart.

### Mandarin with Xiaoxiao

Start with a working Heart setup. The Mandarin installer requires pip and setuptools in the isolated environment to build jieba. If you created a fresh environment without setuptools, run `"$py" -m pip install setuptools` in the same Terminal session.

1. In DiveSpeak, choose **Speech → Set Up Mandarin…**.
2. Select the configured **.venv** directory. The picker shows hidden folders. For the default location, press **⇧⌘G** and enter `~/Library/Application Support/DiveSpeak/.venv`.
3. Choose **Install & Test**. DiveSpeak installs missing [Mandarin packages](Source/mandarin_setup.py) from PyPI, checks imports and verifies the [Xiaoxiao voice](https://huggingface.co/hexgrad/Kokoro-82M/blob/main/voices/zf_xiaoxiao.pt). It tests both voices offline.
4. Select **Kokoro · Heart + Xiaoxiao** and try `你好，今天好吗？` followed by `See you at six.`.

The worker uses Xiaoxiao for Mandarin and Heart for embedded English words. Both use the selected speed. If Xiaoxiao is unavailable before playback starts, an installed Mandarin system voice can read the reply. A failure after speech starts stops the reply to avoid repeating it.

<details>
<summary>Mandarin setup from Terminal</summary>

Use the same shell variables as above, with a trusted, isolated `.venv/bin/python` that Terminal can access.

```sh
"$py" -I -B Source/mandarin_setup.py "$venv"
"$py" -I -B Source/kokoro_worker.py --prepare-zh
"$py" -I -B Source/kokoro_worker.py --check-zh
```

The installer verifies the package files before installing them. Xiaoxiao is stored in `~/Library/Application Support/DiveSpeak/voices/zf_xiaoxiao.pt`. Restart DiveSpeak after command-line setup.

</details>

## Using DiveSpeak with Skydive

DiveSpeak is an independent project. [Skydive has its own system requirements](https://help.openai.com/en/articles/20001745-using-skydive-on-mac-and-windows), including macOS 26 or later on Mac.

For occasional spoken replies, right-click the orb and open **Instructions**. Copy the [suggested instructions](Skydive%20instructions.txt) to Skydive’s custom instructions, leave the editor empty and ask for a spoken reply.

**Upgrading from the bar?** Refresh the instructions in Skydive. The new version asks Skydive to bring DiveSpeak forward, press **⌘L** and verify that the **Spoken reply** field is empty and focused before typing. The orb itself has no hidden text field.

### Auto-read (experimental)

Auto-read is off by default. It uses Apple Vision to recognize new English or Chinese replies in one Skydive window. Use headphones or mute Skydive’s microphone to avoid feedback. Disable any instruction that also types replies into DiveSpeak.

1. Choose Kokoro and wait for **Ready**. Leave a harmless reply visible in Skydive.
2. Click **Auto-read Skydive…** and select only the reply overlay in the macOS window picker. If the overlay is missing, cancel and use manual playback.
3. Wait for **Auto-read on**. The first visible reply establishes a silent baseline. Ask for another short reply and leave it visible for several seconds.
4. Use the up chevron to return to the orb. Click the orb with the green dot, switch voices or close the window to end the session and clear the queue.

DiveSpeak checks the selected window at most once a second. It waits for stable text and filters likely duplicates. Allow about two to four seconds after a reply settles, plus synthesis time. Brief or nearly identical answers can be missed. A long pause can cause a partial reading. Manual input takes priority. Auto-read pauses before a fourth playback within 30 seconds to limit feedback.

## Privacy

Speech runs locally. DiveSpeak saves settings and keeps reply text and playback audio in memory. Initial Kokoro setup needs internet access.

Auto-read checks the selected window’s owner and discards each image after recognition. It saves no video and captures no microphone audio. It keeps up to two waiting replies and eight recent normalized replies in memory. The filters can miss sensitive text, so only select a window whose contents are safe to read aloud.

## Troubleshooting

| Symptom | What to check |
| --- | --- |
| Kokoro stays on Loading or shows an error | Right-click the orb for details. Run the offline `--check` command with the configured interpreter. Switch to a Mac voice to keep reading. |
| The environment is inside Documents | Use the folder picker described below. Terminal and DiveSpeak can have different access. |
| Chinese uses a Mac voice | Check that **Heart + Xiaoxiao** appears in the voice menu. Run `--check-zh` to test both languages. |
| A highlight is slightly early or late | Mac voices report word ranges directly. Kokoro estimates timing when model tokens do not match the written words, such as numbers spoken in full. |

To [select just the environment folder](https://developer.apple.com/forums/thread/125182) before Python starts, quit DiveSpeak and run the following command. Choose the configured `.venv` and select **Playback Only** to retry a working installation. A rebuilt app may need a fresh selection.

```sh
open build/DiveSpeak.app --args --setup-mandarin
```

## Tests

These tests need Python 3 and a Mac audio output device. They use simulated workers, silent audio buffers and generated images. They do not download models, install packages or open a screen capture session.

```sh
python3 -B -m unittest discover -s Source -p 'test_*.py'
bash Source/build.sh --test
bash Source/build.sh --test-bridge
bash Source/build.sh --test-reader
```

For a live check, play a long reply, stop it midway and start another. Switch between English and Mandarin and hover over the orb to confirm that the voice ID changes while the Kokoro worker stays the same.

## License

DiveSpeak’s source is available under the [MIT license](LICENSE). Dependencies, voice files and model weights have [separate terms](THIRD_PARTY.md). The repository includes source, tests, documentation and app screenshots. It contains no model weights, speech recordings or Python environment.
