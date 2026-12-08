"""Run the same display-independent Ghostty and font tests on every CI platform."""
import os
from pathlib import Path
import subprocess
import tempfile
import unittest


def output(*args):
    return subprocess.check_output(args, text=True, stderr=subprocess.STDOUT, timeout=30)


class DesktopRegressions(unittest.TestCase):
    def test_ghostty_configuration(self):
        config = Path(os.environ.get("XDG_CONFIG_HOME", str(Path.home() / ".config"))) / "ghostty/config"
        self.assertTrue(config.is_file(), f"Missing installed configuration: {config}")
        output("ghostty", "+validate-config", f"--config-file={config}")
        # Make sure that a broken configuration cannot silently pass this gate.
        with tempfile.TemporaryDirectory() as directory:
            invalid = Path(directory) / "invalid"
            invalid.write_text("not-a-real-ghostty-option = true\n")
            result = subprocess.run(["ghostty", "+validate-config", f"--config-file={invalid}"],
                                    capture_output=True, text=True, timeout=30)
            self.assertNotEqual(result.returncode, 0, "Ghostty accepted an unknown option")

    def test_ghostty_discovers_font(self):
        self.assertIn("JetBrainsMono Nerd Font", output("ghostty", "+list-fonts"))

    def test_font_glyphs(self):
        family, filename = output("fc-match", "--format=%{family}\n%{file}\n",
                                  "JetBrainsMono Nerd Font:style=Regular").strip().splitlines()
        self.assertIn("JetBrainsMono Nerd Font", family, "Fontconfig selected a fallback font")
        charset = output("fc-query", "--format=%{charset}", filename)
        ranges = [tuple(int(part, 16) for part in item.split("-")) for item in charset.split()]
        # ASCII, the Powerline separator, and the folder icon used by the dotfiles.
        for codepoint in (0x41, 0xE0B0, 0xF07B):
            self.assertTrue(any(parts[0] <= codepoint <= parts[-1] for parts in ranges),
                            f"The installed font lacks U+{codepoint:04X}")


if __name__ == "__main__":
    unittest.main()
