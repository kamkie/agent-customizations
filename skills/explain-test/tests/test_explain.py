import importlib.util
import json
import shutil
import subprocess
import sys
import tempfile
import unittest
import zipfile
from pathlib import Path
from unittest.mock import patch

root = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(root/"scripts"))
import explain

sandbox = Path(sys.argv.pop(1)) if len(sys.argv) > 1 and Path(sys.argv[1]).is_dir() else None


def example(path):
    return json.loads((root/path).read_text(encoding="utf-8").split("```json")[1].split("```")[0])


class Explanation(unittest.TestCase):
    def setUp(self):
        self.story = example("SKILL.md")
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        self.base = Path(self.temp.name)

    def test_modes(self):
        explain.validate(self.story)
        notes, cues = explain.timeline(self.story)
        self.assertIn("editor.test:16", notes)
        self.assertIn("00:00:05,000 --> 00:00:10,000", cues)
        self.assertIn("Actual: Title is empty", cues)
        self.story["mode"] = "diagnosis"
        self.story["steps"].append(example("references/evidence.md"))
        explain.validate(self.story)
        self.assertIn("Confidence: unknown", explain.timeline(self.story)[0])
        self.story["steps"] = self.story["steps"][:1]
        self.story["mode"] = "demo"
        explain.validate(self.story)

    def test_incomplete_evidence(self):
        with self.assertRaisesRegex(ValueError, "at least one step"):
            explain.validate(dict(mode="demo", title="Save", run="run"))
        with self.assertRaisesRegex(ValueError, "JSON objects"):
            explain.validate(dict(self.story, steps=[None]))
        for change in [dict(expected=""), dict(seconds=-2), dict(image="bad.png"),
                       dict(confidence="confirmed"), dict(frame=0), dict(source="")]:
            story = example("SKILL.md")
            story["steps"][-1].update(change)
            with self.assertRaises(ValueError):
                explain.validate(story)
        self.story["mode"] = "diagnosis"
        self.story["steps"].append(dict(caption="Cause", detail="Maybe", source="logs"))
        with self.assertRaises(ValueError):
            explain.validate(self.story)

    def trace(self, data):
        path = self.base/"trace.zip"
        with zipfile.ZipFile(path, "w") as archive:
            for i in [1, 2]:
                archive.writestr(f"{i}.trace", json.dumps({
                    "type": "screencast-frame", "timestamp": 10, "sha1": str(i), "pageId": str(i)
                }))
            archive.writestr("resources/2", data)
        return path

    def test_frame_identity(self):
        items = list(explain.events(self.trace(b"")))
        self.assertEqual([(i["frame"], i["page"]) for i in items], [(1, "1"), (2, "2")])

    def test_whitespace_sidecars(self):
        self.story["steps"][-1]["expected"] = "Hello\n\nworld"
        self.story["steps"][-1]["actual"] = "Hello world"
        notes, cues = explain.timeline(self.story)
        self.assertIn("Expected: 'Hello\\n\\nworld'", notes)
        self.assertIn("Actual: 'Hello world'", notes)
        self.assertEqual(len(cues.strip().split("\n\n")), 2)

    @unittest.skipUnless(importlib.util.find_spec("PIL"), "Pillow unavailable")
    def test_whitespace_rendering(self):
        from PIL import ImageChops
        pairs = [
            ("Hello\nworld", "Hello world"),
            ("Hello\r\nworld", "Hello\nworld"),
            ("Hello ", "Hello"),
            (" Hello", "Hello"),
            ("Hello  world", "Hello world"),
            ("Hello\tworld", "Hello world"),
            ("The quick brown fox  jumps over the lazy dog",
             "The quick brown fox jumps over the lazy dog"),
            ("Line 1\nLine 2", "Line 1\nLine 3"),
        ]
        for expected, actual in pairs:
            story = example("SKILL.md")
            story["steps"][-1]["expected"] = expected
            story["steps"][-1]["actual"] = actual
            canvas = explain.scene(story, 1, self.base)
            left = canvas.crop((95, 220, 585, 405))
            right = canvas.crop((690, 220, 1180, 405))
            self.assertIsNotNone(
                ImageChops.difference(left, right).getbbox(),
                f"Comparison card hid mismatch between {expected!r} and {actual!r}",
            )
        first = example("SKILL.md")
        second = example("SKILL.md")
        first["steps"][0]["detail"] = "Line 1\nLine 2"
        second["steps"][0]["detail"] = "Line 1 Line 2"
        self.assertIsNotNone(
            ImageChops.difference(
                explain.scene(first, 0, self.base),
                explain.scene(second, 0, self.base),
            ).getbbox()
        )
        for title, collapsed in [("Keep a saved draft\n", "Keep a saved draft"), ("A\n\nB", "A B")]:
            plain = dict(example("SKILL.md"), title=collapsed)
            multiline_title = dict(example("SKILL.md"), title=title)
            self.assertIsNone(
                ImageChops.difference(
                    explain.scene(plain, 0, self.base),
                    explain.scene(multiline_title, 0, self.base),
                ).getbbox()
            )

    @unittest.skipUnless(importlib.util.find_spec("PIL") and
                         (shutil.which("ffmpeg") or importlib.util.find_spec("imageio_ffmpeg")),
                         "Media dependencies unavailable")
    def test_movie(self):
        from PIL import Image
        image = self.base/"sample.png"
        Image.new("RGB", (200, 200), "blue").save(image)
        self.trace(image.read_bytes())
        source = "tests/e2e/checkout/CheckoutPersistence.integration.spec.ts:123"
        self.story["steps"][0] = dict(caption="Save", source=source, trace="trace.zip",
                                      frame=2, focus=[1, 2, 60, 50], seconds=1)
        path = self.base/"story.json"
        path.write_text(json.dumps(self.story), encoding="utf-8")
        output = self.base/"out"
        broken = self.base/"broken.json"
        broken.write_text(json.dumps(self.story).replace("Title is empty", "X" * 1000))
        with self.assertRaisesRegex(ValueError, "Shorten scene 2"):
            explain.render(broken, output)
        with patch.object(explain, "subprocess", wraps=subprocess) as proc:
            proc.PIPE = subprocess.PIPE
            proc.Popen.side_effect = lambda cmd, **kw: subprocess.Popen(
                [sys.executable, "-c", "import sys; sys.exit(3)"], **kw)
            with self.assertRaisesRegex(ValueError, "FFmpeg stopped with exit code 3"):
                explain.render(path, output)
        self.assertFalse(output.exists())
        explain.render(path, output)
        self.assertIn(b"ftyp", (output/"test.mp4").read_bytes()[:32])
        self.assertIn("00:00:06,000", (output/"captions.srt").read_text(encoding="utf-8"))
        self.assertIn("Actual:", (output/"timeline.md").read_text(encoding="utf-8"))
        self.assertIn(source, (output/"timeline.md").read_text(encoding="utf-8"))
        with self.assertRaises(FileExistsError):
            explain.render(path, output)

    @unittest.skipUnless(sandbox, "Run through scripts/test.ps1 for installation")
    def test_installations(self):
        for home in ("codex", "claude", "copilot", "antigravity/plugins/agent-customizations"):
            installed = sandbox/home/"skills/explain-test"
            for name in ("SKILL.md", "scripts/explain.py", "references/evidence.md"):
                self.assertEqual((installed/name).read_bytes(), (root/name).read_bytes())
            self.assertFalse((installed/"tests").exists())


if __name__ == "__main__":
    unittest.main()
