"""No network, subprocesses or real virtual environments in these setup tests."""

from pathlib import Path
from types import SimpleNamespace
import unittest
from unittest.mock import patch

import mandarin_setup as setup


ROOT = Path("/example/.venv")
SITE = ROOT / "lib/python3.12/site-packages"


class InstallerTests(unittest.TestCase):
    def setUp(self):
        self.pip = self.patch(setup.subprocess, "run")
        self.opener = self.patch(setup.urllib.request, "build_opener")

    def patch(self, obj, name, *args, **kwargs):
        change = patch.object(obj, name, *args, **kwargs)
        self.addCleanup(change.stop)
        return change.start()

    def test_refuse_global_or_different_venv(self):
        self.patch(setup, "sys", SimpleNamespace(flags=SimpleNamespace(isolated=1),
                                                prefix=str(ROOT), base_prefix=str(ROOT)))
        for root in [ROOT, Path("/elsewhere/.venv"), Path(".venv")]:
            with self.assertRaises(setup.SetupError):
                setup.setup(root)
        self.pip.assert_not_called()
        self.opener.assert_not_called()

    def test_refuse_external_package_path(self):
        self.patch(setup, "sys", SimpleNamespace(flags=SimpleNamespace(isolated=1), prefix=str(ROOT),
                                                base_prefix="/usr", executable=str(ROOT / "bin/python")))
        self.patch(Path, "read_text", return_value="include-system-site-packages = false\n")
        self.patch(setup.sysconfig, "get_path", return_value="/usr/local/lib")
        with self.assertRaisesRegex(setup.SetupError, "paths leave"):
            setup.setup(ROOT)
        self.pip.assert_not_called()
        self.opener.assert_not_called()

    def test_missing_build_tools_do_not_trigger_downloads(self):
        self.patch(setup, "check_environment", return_value=SITE)
        self.patch(setup, "version", side_effect=lambda name, _: "25" if name == "pip" else None)
        with self.assertRaisesRegex(setup.SetupError, "setuptools"):
            setup.setup(ROOT)
        self.pip.assert_not_called()
        self.opener.assert_not_called()

    def test_hash_mismatch_prevents_installation(self):
        self.patch(setup.tempfile, "TemporaryDirectory").return_value.__enter__.return_value = "/example/stage"
        self.opener.return_value.open.return_value.__enter__.return_value.read.return_value = b"wrong"
        with self.assertRaisesRegex(setup.SetupError, "checksum"):
            setup.install(ROOT, ["jieba"])
        url = self.opener.return_value.open.call_args.args[0]
        self.assertTrue(url.startswith("https://files.pythonhosted.org/packages/"))
        self.pip.assert_not_called()

    def test_local_pip_is_closed_to_extra_downloads(self):
        self.patch(setup.tempfile, "TemporaryDirectory").return_value.__enter__.return_value = "/example/stage"
        self.patch(setup, "fetch", return_value="/example/stage/example.whl")
        self.pip.return_value.returncode = 0
        setup.install(ROOT, ["proces"])
        args, kwargs = self.pip.call_args
        command = args[0]
        self.assertEqual(command[:5], [setup.sys.executable, "-I", "-B", "-m", "pip"])
        for flag in ["--no-index", "--no-deps", "--no-build-isolation", "--require-virtualenv"]:
            self.assertIn(flag, command)
        self.assertEqual(kwargs["env"]["PIP_CONFIG_FILE"], setup.os.devnull)
        self.assertNotIn("PIP_EXTRA_INDEX_URL", kwargs["env"])
        self.opener.assert_not_called()

    def test_only_missing_packages_are_installed_and_imports_checked(self):
        self.patch(setup, "check_environment", return_value=SITE)
        packages = {"kokoro": "0.9.4", "misaki": "0.9.4", "pip": "25", "setuptools": "80",
                    "pypinyin": "0.55.0"}
        self.patch(setup, "version", side_effect=lambda name, _: packages.get(name))
        modules = self.patch(setup.importlib, "import_module", return_value=SimpleNamespace(__file__=SITE / "a.py"))

        def add(_, missing):
            packages.update({name: setup.PACKAGES[name][0] for name in missing})

        install = self.patch(setup, "install", side_effect=add)
        self.assertIn("pypinyin 0.55.0", setup.setup(ROOT))
        install.assert_called_once_with(ROOT, ["jieba", "ordered-set", "cn2an", "pypinyin-dict", "proces"])
        self.assertEqual([c.args[0] for c in modules.call_args_list],
                         ["jieba", "ordered_set", "pypinyin", "cn2an", "pypinyin_dict", "proces", "misaki.zh"])
        setup.setup(ROOT)
        install.assert_called_once()
        modules.side_effect = ImportError("private path")
        with self.assertRaises(setup.SetupError) as failure:
            setup.setup(ROOT)
        self.assertNotIn("private path", str(failure.exception))


if __name__ == "__main__":
    unittest.main()
