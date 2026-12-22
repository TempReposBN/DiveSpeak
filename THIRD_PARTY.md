# Third-party licenses

The [MIT license](LICENSE) covers DiveSpeak’s own source code. This repository
bundles no Python wheels, executables, model weights, voice files or audio recordings.
The components below are installed separately and retain their own licenses.

## Optional Kokoro voice

| Component | Upstream license |
| --- | --- |
| [Kokoro 0.9.4](https://pypi.org/project/kokoro/0.9.4/) | [Apache-2.0](https://github.com/hexgrad/kokoro/blob/main/LICENSE) |
| [Kokoro-82M](https://huggingface.co/hexgrad/Kokoro-82M), [Heart](https://huggingface.co/hexgrad/Kokoro-82M/blob/main/voices/af_heart.pt) and [Xiaoxiao](https://huggingface.co/hexgrad/Kokoro-82M/blob/main/voices/zf_xiaoxiao.pt) | Apache-2.0 |
| [Misaki](https://github.com/hexgrad/misaki/blob/main/LICENSE), [Hugging Face Hub](https://github.com/huggingface/huggingface_hub/blob/main/LICENSE) and [Transformers](https://github.com/huggingface/transformers/blob/main/LICENSE) | Apache-2.0 |
| [PyTorch 2.7.1](https://github.com/pytorch/pytorch/blob/v2.7.1/LICENSE) and [NumPy](https://github.com/numpy/numpy/blob/main/LICENSE.txt) | BSD-3-Clause |
| [spaCy](https://github.com/explosion/spaCy/blob/master/LICENSE) and [en_core_web_sm 3.8.0](https://github.com/explosion/spacy-models/blob/master/meta/en_core_web_sm-3.8.0.json) | MIT |
| [espeakng-loader wrapper](https://github.com/thewh1teagle/espeakng-loader/blob/main/LICENSE) | MIT |
| [eSpeak NG engine](https://github.com/espeak-ng/espeak-ng#license-information) and [phonemizer-fork](https://pypi.org/project/phonemizer-fork/) | GPL-3.0-or-later |

The optional [Mandarin setup](Source/mandarin_setup.py) uses the PyPI distributions
[jieba](https://pypi.org/project/jieba/0.42.1/), [ordered-set](https://pypi.org/project/ordered-set/4.1.0/),
[pypinyin](https://pypi.org/project/pypinyin/0.56.0/), [cn2an](https://pypi.org/project/cn2an/0.5.24/),
[pypinyin-dict](https://pypi.org/project/pypinyin-dict/0.9.0/) and
[proces](https://pypi.org/project/proces/0.1.7/). Their upstream terms apply
separately. The [pinyin-data](https://github.com/mozillazg/pinyin-data)
and [phrase-pinyin-data](https://github.com/mozillazg/phrase-pinyin-data)
dictionaries used by pypinyin-dict include data from multiple sources.
Review the source-specific notices, including [CC-CEDICT](https://cc-cedict.org/wiki/start),
before redistributing dictionary files.

[Misaki’s pronunciation fallback](https://github.com/hexgrad/misaki/blob/main/misaki/espeak.py)
can load the eSpeak NG shared library inside the Python worker. Before distributing
a packaged runtime, review the licenses of every included component, including
the [GPL requirements for distributing source and binaries](https://github.com/espeak-ng/espeak-ng/blob/master/COPYING).

## macOS voices

DiveSpeak uses the system voices installed on your Mac. Apple restricts the use
of these voices in original content to personal, noncommercial projects and limits
recording and public sharing. Check the license for your macOS version before
recording or sharing speech. See [macOS Tahoe, section 2.F](https://www.apple.com/legal/sla/docs/macOSTahoe.pdf#page=3).
