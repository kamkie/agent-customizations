import copy
import json
import os
import re
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

root = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(root/"scripts"))
import review

installed = []
if len(sys.argv) > 1 and Path(sys.argv[1]).is_dir():
    sandbox = Path(sys.argv.pop(1)).absolute()
    installed = [sandbox/home/"skills/review-by-change" for home in
                 ("codex", "claude", "copilot", "antigravity/plugins/agent-customizations")]


def commit(message):
    review.git("add", "-A")
    review.git("-c", "user.name=Test", "-c", "user.email=test@example.com",
               "-c", "commit.gpgsign=false", "commit", "-qm", message)
    return review.git("rev-parse", "HEAD").decode().strip()


def change(title, scope, *pairs):
    return dict(title=title, scope=scope, before="Local", after="Shared",
                question="Check equality", diffs=list(pairs))


class Review(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        temp = tempfile.TemporaryDirectory()
        cls.addClassCleanup(temp.cleanup)
        cls.addClassCleanup(os.chdir, Path.cwd())
        os.chdir(temp.name)
        review.git("init", "-q")
        review.git("config", "core.autocrlf", "false")
        Path("before.py").write_bytes(b"limit = 3 # caf\xe9\n")
        Path("policy.md").write_bytes(b"Three days\nRed label\n"+b"untouched\n"*10+b"unrelated secret\n")
        base = commit("base")
        Path("before.py").unlink()
        Path("new component.py").write_bytes(b"limit = 2")
        Path("policy.md").write_bytes(b"Two days\nBlue </script><script>bad()</script>\n"+b"untouched\n"*10+b"unrelated secret\n")
        Path("raw.bin").write_bytes(b"\0\1")
        head = commit("move and edit")
        cls.plan = dict(base=base, head=head, title="Example",
                        changes=[change("Deadline", "f1-3", ["Move", "1a1", "2b1"],
                                        ["Policy", "3a1", "3b1"]),
                                 change("Color", "3a2 3b2", ["Label", "3a2", "3b2"])])
        cls.data = review.collect(base, head)

    def test_subdirectory(self):
        root_dir = Path.cwd()
        Path("nested").mkdir()
        try:
            os.chdir("nested")
            for mode in ("LITERAL", "GLOB", "NOGLOB", "ICASE"):
                with self.subTest(mode=mode), patch.dict(os.environ, {f"GIT_{mode}_PATHSPECS": "1"}):
                    data = review.collect(self.plan["base"], self.plan["head"])
                    self.assertEqual(self.data, data)
        finally:
            os.chdir(root_dir)

    def test_inventory(self):
        data = review.compile_plan(copy.deepcopy(self.data), self.plan)
        self.assertEqual([[2, 2], [1, 1]], [s["counts"] for s in data["stories"]])
        self.assertEqual([0, 1, 2], data["stories"][0]["files"])
        self.assertEqual(2, len(data["notes"]))
        self.assertIn("raw.bin", data["notes"][1])
        self.assertIn("non-UTF-8", data["notes"][0])
        self.assertIn(r"caf\xe9", data["files"][0]["a"][0])
        self.assertFalse(data["files"][1]["eol"][1])
        self.assertEqual([[1, 1]], data["stories"][0]["focus"][0][-1])

    def test_ownership(self):
        for scope, reason in [("f1", "unassigned"), ("f1-3 3b2", "conflict"),
                              ("f1-3 3b10", "Empty selector"), ("h0", "Invalid")]:
            with self.subTest(scope=scope), self.assertRaisesRegex(ValueError, reason):
                review.assign(self.data, [dict(self.plan["changes"][0], scope=scope), self.plan["changes"][1]])
        owners = review.assign(self.data, [dict(scope="f1-3"), dict(scope="h3"), dict(scope="3b2")])
        self.assertEqual([0, 1, 2], [owners[p] for p in [(0, "a", 1), (2, "a", 2), (2, "b", 2)]])

    def test_bad_evidence(self):
        with self.assertRaisesRegex(ValueError, "Stale"):
            review.compile_plan(self.data, dict(self.plan, head=self.plan["base"]))
        for pair in [[None, None], ["1b1", "2b1"], ["3a15", None], ["3a2", "3b2"]]:
            plan = copy.deepcopy(self.plan)
            plan["changes"][0]["diffs"] = [["Unrelated", *pair]]
            with self.subTest(pair=pair), self.assertRaises(ValueError):
                review.compile_plan(self.data, plan)

    def test_drift(self):
        work = Path("changed-inventory")
        review.scan(self.plan["base"], self.plan["head"], work)
        (work/"plan.json").write_text(json.dumps(self.plan), encoding="utf-8")
        (work/"patch.txt").write_text("truncated", encoding="utf-8")
        with self.assertRaisesRegex(ValueError, "Inventory changed: patch.txt"):
            review.main(["check", str(work)])

    def test_end_to_end(self):
        for number, skill in enumerate(installed or [root]):
            work = Path(str(number))
            def execute(*args):
                subprocess.run([sys.executable, "-B", str(skill/"scripts/review.py"), *args], check=True)
            execute("scan", self.plan["base"], self.plan["head"], work)
            self.assertIn("3b2 Blue", (work/"patch.txt").read_text(encoding="utf-8"))
            self.assertIn("h3 3a1-2 3b1-2", (work/"ranges.txt").read_text(encoding="utf-8"))
            (work/"plan.json").write_text(json.dumps(self.plan), encoding="utf-8")
            execute("render", work, work/"report.html")
            report = (work/"report.html").read_text(encoding="utf-8")
            self.assertNotIn("unrelated secret", report)
            self.assertNotIn("<script>bad()", report)
            raw = re.search(r'id="data">(.*?)</script>', report, re.S)[1]
            data = json.loads(raw)
            self.assertIn("bad()", data["files"][2]["b"]["2"])
            self.assertEqual("change-2", data["files"][2]["changes"]["b"]["2"])


if __name__ == "__main__":
    unittest.main()
