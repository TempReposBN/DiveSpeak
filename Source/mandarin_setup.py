"""Explicit setup for the Kokoro environment chosen in DiveSpeak's folder picker."""

import contextlib
import hashlib
import importlib
from importlib import metadata
import os
from pathlib import Path
import re
import subprocess
import sys
import sysconfig
import tempfile
import urllib.request


# The five misaki[zh] extras and cn2an's dependency, proces. Only these PyPI
# artifacts are eligible. pip only receives local, already verified files.
PYPI = "https://files.pythonhosted.org/packages/"
PACKAGES = {
    "jieba": ("0.42.1", "055ca12f62674fafed09427f176506079bc135638a14e23e25be909131928db2",
              "c6/cb/18eeb235f833b726522d7ebed54f2278ce28ba9438e3135ab0278d9792a2/jieba-0.42.1.tar.gz"),
    "ordered-set": ("4.1.0", "046e1132c71fcf3330438a539928932caf51ddbc582496833e23de611de14562",
                    "33/55/af02708f230eb77084a299d7b08175cff006dea4f2721074b92cdb0296c0/ordered_set-4.1.0-py3-none-any.whl"),
    "pypinyin": ("0.56.0", "6b7d286e06e362ad8a099112e0b53ab0159fb9e6239940f50b27b2873eba24fa",
                 "56/b3/22faa9366922669d356cb01edf1daae4d7bc8cdbe9738c4e3c8d6eb6bc03/pypinyin-0.56.0-py2.py3-none-any.whl"),
    "cn2an": ("0.5.24", "3d57d862a56133070ba6a737b8095bfc94716b41b7684e7a98d2d5b049495db7",
              "8c/e6/f3436a83c6dddc306ee8d6cf7dc1b90a5a3496ae66d9392100c0c5c3f578/cn2an-0.5.24-py3-none-any.whl"),
    "pypinyin-dict": ("0.9.0", "10cfbe40af87d704b867533177be8cd72837da9e224755dd275798e88097067a",
                      "41/8f/add772a61256a9ac91d95bf5ec3dffc1de97c8e5da53d40655044b2e1509/pypinyin_dict-0.9.0-py2.py3-none-any.whl"),
    "proces": ("0.1.7", "308325bbc96877263f06e57e5e9c760c4b42cc722887ad60be6b18fc37d68762",
               "6f/88/06cc0c7d890ed8d7e16ef0e56880dea516a21643fb1f3a69a50f4cc6f716/proces-0.1.7-py3-none-any.whl"),
}


class SetupError(Exception):
    """Fixed messages safe to show without exposing local paths or library output."""


def check_environment(root):
    cfg = root / "pyvenv.cfg"
    if (not sys.flags.isolated or not root.is_absolute() or root.name != ".venv"
            or Path(sys.prefix) != root or sys.prefix == sys.base_prefix
            or Path(sys.executable).parent != root / "bin" or root.resolve() != root
            or cfg.is_symlink() or not re.search(r"(?im)^include-system-site-packages\s*=\s*false\s*$",
                                                cfg.read_text(encoding="utf-8"))):
        raise SetupError("Choose the configured isolated Kokoro .venv folder.")
    for key in ("purelib", "platlib", "scripts", "data"):
        if not Path(sysconfig.get_path(key)).resolve().is_relative_to(root):
            raise SetupError("The installation paths leave this environment. Setup stopped.")
    site = Path(sysconfig.get_path("purelib")).resolve()
    if not site.is_dir() or not os.access(site, os.W_OK):
        raise SetupError("DiveSpeak needs write access to the selected .venv package folder.")
    for name in ("kokoro", "misaki"):
        if version(name, site) != "0.9.4":
            raise SetupError("Choose an environment with Kokoro and Misaki 0.9.4 installed.")
    return site


def version(name, site):
    try:
        dist = metadata.distribution(name)
    except metadata.PackageNotFoundError:
        return None
    if Path(dist.locate_file("")).resolve() != site:
        raise SetupError("Found a package outside the selected environment. Setup stopped.")
    return dist.version


class NoRedirect(urllib.request.HTTPRedirectHandler):
    def redirect_request(self, *args):
        return None


def fetch(name, folder):
    _, digest, path = PACKAGES[name]
    opener = urllib.request.build_opener(urllib.request.ProxyHandler({}), NoRedirect())
    try:
        with opener.open(PYPI + path, timeout=30) as response:
            data = response.read(24 * 1024 * 1024)
    except OSError:
        raise SetupError(f"Could not fetch {name} from PyPI. Check the connection and retry.")
    if hashlib.sha256(data).hexdigest() != digest:
        raise SetupError(f"The PyPI checksum for {name} did not match. Setup stopped.")
    target = folder / Path(path).name
    with target.open("xb") as out:
        out.write(data)
    return str(target)


def install(root, missing):
    with tempfile.TemporaryDirectory(prefix="mandarin-", dir=root) as temp:
        files = [fetch(name, Path(temp)) for name in missing]
        # jieba ships as source. Fail if this environment cannot build it.
        # Do not inherit pip settings, credentials or alternate package indexes.
        command = [sys.executable, "-I", "-B", "-m", "pip", "--isolated", "--require-virtualenv",
                   "--disable-pip-version-check", "--no-input", "--no-cache-dir", "install",
                   "--no-index", "--no-deps", "--no-build-isolation", "--no-compile", *files]
        env = {"HOME": temp, "TMPDIR": temp, "PATH": str(root / "bin") + os.pathsep + os.defpath,
               "PIP_CONFIG_FILE": os.devnull, "PYTHONDONTWRITEBYTECODE": "1"}
        result = subprocess.run(command, cwd=temp, env=env, stdin=subprocess.DEVNULL,
                                stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, timeout=120)
        if result.returncode:
            raise SetupError("Local pip installation failed. Check .venv write access and existing jieba build tools.")


def setup(root):
    site = check_environment(root)
    expected = {name: version(name, site) for name in PACKAGES}
    missing = [name for name, value in expected.items() if value is None]
    if missing:
        if not version("pip", site) or ("jieba" in missing and not version("setuptools", site)):
            raise SetupError("Setup needs pip and existing setuptools to build jieba. No build tools were downloaded.")
        if "cn2an" in missing and expected["proces"] and expected["proces"] != PACKAGES["proces"][0]:
            raise SetupError("Check the existing proces version before adding cn2an. Setup left it unchanged.")
        install(root, missing)
        importlib.invalidate_caches()
    results = []
    for name, previous in expected.items():
        current = version(name, site)
        if current != (previous or PACKAGES[name][0]):
            raise SetupError(f"Could not verify {name} in the selected environment.")
        results.append(f"{name} {current}")
    for name in [*PACKAGES, "misaki.zh"]:
        try:
            module = importlib.import_module(name.replace("-", "_"))
            paths = [module.__file__] if module.__file__ else list(module.__path__)
            if not paths or any(not Path(path).resolve().is_relative_to(site) for path in paths):
                raise ImportError()
        except Exception:
            raise SetupError(f"Import check failed for {name}. Check the selected Kokoro environment.")
    return "Verified imports including misaki.zh. " + ", ".join(results)


if __name__ == "__main__":
    if len(sys.argv) != 2:
        sys.exit("Select the Kokoro .venv folder in DiveSpeak.")
    try:
        with open(os.devnull, "w") as sink, contextlib.redirect_stdout(sink), contextlib.redirect_stderr(sink):
            message = setup(Path(sys.argv[1]))
    except SetupError as error:
        print(error)
        sys.exit(1)
    except Exception:
        print("Setup stopped. Check access to the selected .venv folder and retry.")
        sys.exit(1)
    print(message)
