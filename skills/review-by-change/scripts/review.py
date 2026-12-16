"""Build a behavior-oriented Git review from an agent's revision-bound plan."""
import difflib
import hashlib
import html
import json
import os
import re
import subprocess
import sys
from pathlib import Path


def git(*args):
    # Per-file paths use explicit top-level literal magic, independent of shell defaults.
    env = os.environ.copy()
    for mode in ("LITERAL", "GLOB", "NOGLOB", "ICASE"):
        env.pop(f"GIT_{mode}_PATHSPECS", None)
    return subprocess.check_output(["git", "--no-pager", *args], env=env)


def require(condition, message):
    if not condition:
        raise ValueError(message)


def lines(data):
    # Keep CRs and byte offsets. Git's line separator is always LF.
    return data.removesuffix(b"\n").split(b"\n") if data else []


def collect(base, head):
    for sha in (base, head):
        require(re.fullmatch(r"[a-f0-9]{40}(?:[a-f0-9]{24})?", sha)
                and git("cat-file", "-t", sha).strip() == b"commit", "Expected full commit IDs")
    flags = ["--no-ext-diff", "--no-color", "--no-textconv", "--no-renames", "--no-relative",
             "--diff-algorithm=myers", "--no-indent-heuristic", "--inter-hunk-context=0"]
    raw = git("diff", *flags, "--raw", "--no-abbrev", "-z", base, head, "--").split(b"\0")
    stats = {}
    for stat in git("diff", *flags, "--numstat", "-z", base, head, "--").split(b"\0")[:-1]:
        plus, minus, name = stat.split(b"\t", 2)
        stats[name] = (plus, minus)
    files, hunks, notes = [], [], []
    for row, name in zip(raw[::2], raw[1::2]):
        path = name.decode(errors="backslashreplace")
        old_mode, new_mode, old, new, kind = row.decode().lstrip(":").split()
        plus, minus = stats.pop(name)
        if b"-" in (plus, minus) or "160000" in (old_mode, new_mode) or plus == minus == b"0":
            notes.append(f"{path} · {kind} · {old_mode} → {new_mode} · {old[:12]} → {new[:12]} (binary, submodule or metadata)")
            continue
        if old_mode != new_mode and kind not in ("A", "D"):
            notes.append(f"{path} · mode {old_mode} → {new_mode}")
        blobs = [git("cat-file", "blob", oid) if oid.strip("0") else b"" for oid in (old, new)]
        a, b = map(lines, blobs)
        patch = git("diff", *flags, "-U0", base, head, "--", ":(top,literal)" + os.fsdecode(name))
        expected = [0, 0]
        pos = dest = 0
        for match in re.finditer(rb"^@@ -(\d+)(?:,(\d+))? \+(\d+)(?:,(\d+))? @@", patch, re.M):
            start, d, end, n = [int(x or b"1") for x in match.groups()]
            i, j = start - int(d > 0), end - int(n > 0)
            require(pos <= i <= len(a)-d and dest <= j <= len(b)-n
                    and a[pos:i] == b[dest:j], f"Patch mismatch in {path}")
            hunks.append(dict(f=len(files), i=len(hunks), a=i+1, b=j+1, d=d, n=n))
            pos, dest = i+d, j+n
            expected[0] += d
            expected[1] += n
        require(a[pos:] == b[dest:] and expected == [int(minus), int(plus)], f"Incomplete diff in {path}")
        try:
            left, right = [[v.decode() for v in side] for side in (a, b)]
        except UnicodeDecodeError:
            notes.append(f"{path} · non-UTF-8 bytes displayed as hexadecimal escapes")
            left, right = [[v.decode(errors="backslashreplace") for v in side] for side in (a, b)]
        files.append(dict(p=path, typ=kind, a=left, b=right,
                          minus=int(minus), plus=int(plus), eol=[v.endswith(b"\n") for v in blobs]))
    require(not stats and (files or notes), "Empty or inconsistent Git range")
    return dict(base=base, head=head, files=files, hunks=hunks, notes=notes)


def coordinates(h):
    for side, size in (("a", "d"), ("b", "n")):
        for line in range(h[side], h[side]+h[size]):
            yield h["f"], side, line


def documents(data):
    index = [data["base"], data["head"], *data["notes"]]
    ranges = []
    patch = []
    last = -1
    for h in data["hunks"]:
        i = h["f"]
        file = data["files"][i]
        if i != last:
            last = i
            title = f"\nf{i+1} {file['p']} +{file['plus']} -{file['minus']}"
            index.append(title)
            patch.append(title)
            ranges.append(title)
        sides = [f"{i+1}{s}{h[s]}-{h[s]+h[size]-1}"
                 for s, size in (("a", "d"), ("b", "n")) if h[size]]
        ranges.append(f"h{h['i']+1} " + " ".join(sides))
        title = f"h{h['i']+1} -{h['a']},{h['d']} +{h['b']},{h['n']}"
        patch.append(title)
        snippets = []
        for _, side, line in coordinates(h):
            text = file[side][line-1]
            patch.append(f"{i+1}{side}{line} {text}")
            if text.strip() and len(snippets) < 2:
                snippets.append(text.strip()[:70])
        index.append(title+" "+" ".join(snippets))
    return {name: ("\n".join(body)+"\n").encode() for name, body in
            (("index.txt", index), ("ranges.txt", ranges), ("patch.txt", patch))}


def scan(base, head, work):
    data = collect(base, head)
    work.mkdir(parents=True, exist_ok=True)
    for name, body in documents(data).items():
        with (work/name).open("xb") as out:
            out.write(body)
    print(f"{len(data['files'])} text files, {len(data['hunks'])} hunks, {len(data['notes'])} other records")


def span(text, files, expected=None):
    if text is None and expected:
        return None
    match = re.fullmatch(r"(\d+)([ab])(\d+)(?:-(\d+))?", text)
    require(match, f"Bad range {text}")
    number, side, lo, hi = match.groups()
    i, lo, hi = int(number)-1, int(lo), int(hi or lo)
    require((not expected or side == expected) and 0 <= i < len(files)
            and 1 <= lo <= hi <= len(files[i][side]), f"Invalid {expected or 'scope'} range {text}")
    return i, side, lo, hi


def assign(data, changes):
    files, hunks = data["files"], data["hunks"]
    by_file = [[] for _ in files]
    claims = {}
    for h in hunks:
        for point in coordinates(h):
            by_file[h["f"]].append(point)
            claims[point] = (0, set())
    for i, change in enumerate(changes):
        require(isinstance(change, dict) and isinstance(change.get("scope"), str),
                f"Change {i+1}: expected a space-separated scope")
        for token in change["scope"].split():
            match = re.fullmatch(r"([fh])(\d+)(?:-(\d+))?", token)
            if match:
                t, lo, hi = match.groups()
                lo, hi = int(lo), int(hi or lo)
                require(1 <= lo <= hi <= len(files if t == "f" else hunks), f"Invalid {token}")
                rank = 1 if t == "f" else 2
                points = [p for j in range(lo-1, hi)
                          for p in (by_file[j] if t == "f" else coordinates(hunks[j]))]
            else:
                j, side, lo, hi = span(token, files)
                rank = 3
                points = [(j, side, n) for n in range(lo, hi+1) if (j, side, n) in claims]
            require(points, f"Empty selector {token}")
            for point in points:
                priority, owners = claims[point]
                if rank > priority:
                    claims[point] = rank, {i}
                elif rank == priority:
                    owners.add(i)
    errors = []
    for h in hunks:
        for first, side, line in coordinates(h):
            ids = claims[first, side, line][1]
            if len(ids) != 1:
                reason = "unassigned" if not ids else "conflict "+str(sorted(i+1 for i in ids))
                errors.append(f"h{h['i']+1} {first+1}{side}{line} {reason}")
                break
    require(not errors, "\n".join(errors))
    return {p: next(iter(ids)) for p, (_, ids) in claims.items()}


def comparison(diff, data, owners, idx):
    require(isinstance(diff, list) and len(diff) == 3, f"Change {idx+1}: expected [label, before, after]")
    label, left, right = diff
    require(isinstance(label, str) and label.strip(), "Missing comparison label")
    sides, excerpts, linked = [], [], False
    for text, side in ((left, "a"), (right, "b")):
        block = span(text, data["files"], side)
        if not block:
            sides.append(None)
            excerpts.append([])
            continue
        i, s, lo, hi = block
        sides.append([i, lo, hi])
        excerpts.append(data["files"][i][s][lo-1:hi])
        linked |= any(owners.get((i, s, n)) == idx for n in range(lo, hi+1))
    require(linked, f"Change {idx+1}, comparison outside scope: {diff}")
    rows = []
    for _, a, b, c, d in difflib.SequenceMatcher(None, *excerpts).get_opcodes():
        for k in range(max(b-a, d-c)):
            rows.append([sides[0][1]+a+k if a+k < b else None,
                         sides[1][1]+c+k if c+k < d else None])
    return [label, *sides, rows]


def compile_plan(data, plan):
    require(all(data[k] == plan[k] for k in ("base", "head")), "Stale plan")
    changes = plan["changes"]
    require(isinstance(plan["title"], str) and plan["title"].strip(), "Missing report title")
    require(isinstance(changes, list), "Expected changes array")
    owners = assign(data, changes)
    stories = []
    for i, x in enumerate(changes):
        for k in ["title", "before", "after", "question"]:
            require(isinstance(x[k], str) and x[k].strip(), f"Change {i+1}: missing {k}")
        require(isinstance(x["diffs"], list) and x["diffs"], f"Change {i+1}: missing comparisons")
        stories.append(dict(key=f"change-{i+1}", title=x["title"], before=x["before"],
                            after=x["after"], ask=x["question"], parts=[], files=[], counts=[0, 0],
                            focus=[comparison(d, data, owners, i) for d in x["diffs"]]))
    for f in data["files"]:
        f["changes"] = {"a": {}, "b": {}}
    for h in data["hunks"]:
        rows = {}
        for j, s, n in coordinates(h):
            idx = owners[j, s, n]
            rows.setdefault(idx, [[], []])[s == "b"].append(n)
            data["files"][j]["changes"][s][n] = stories[idx]["key"]
        for idx, (a, b) in rows.items():
            story = stories[idx]
            story["parts"].append([h["i"], a, b])
            story["counts"][0] += len(a)
            story["counts"][1] += len(b)
            if h["f"] not in story["files"]:
                story["files"].append(h["f"])
    data.update(stories=stories, title=plan["title"])
    print(f"{len(stories)} decisions, {sum(len(s['focus']) for s in stories)} comparisons, "
          f"{len(owners)} changed lines, {len(data['notes'])} other records")
    return data


def render(data, output):
    # Embed the requested excerpts, changed lines and adjacent context only.
    mapping = [f["p"] for f in data["files"]], data["hunks"]
    data["mapping"] = hashlib.sha256(json.dumps(mapping).encode()).hexdigest()
    keep = [{s: set() for s in "ab"} for _ in data["files"]]
    for h in data["hunks"]:
        for side, size in (("a", "d"), ("b", "n")):
            keep[h["f"]][side].update(range(h[side]-3, h[side]+h[size]+3))
    for story in data["stories"]:
        for _, left, right, _ in story["focus"]:
            for side, block in (("a", left), ("b", right)):
                if block:
                    i, lo, hi = block
                    keep[i][side].update(range(lo, hi+1))
    for file, ranges in zip(data["files"], keep):
        file["lengths"] = {side: len(file[side]) for side in "ab"}
        for side in "ab":
            file[side] = {n: file[side][n-1] for n in sorted(ranges[side]) if 1 <= n <= len(file[side])}
    assets = Path(__file__).resolve().parents[1] / "assets"
    template = (assets/"report.html").read_text(encoding="utf-8")
    summary = "".join(f"<h2>{html.escape(s['title'])}</h2><p>{html.escape(s['before'])}</p>"
                      f"<p>{html.escape(s['after'])}</p><b>{html.escape(s['ask'])}</b>"
                      for s in data["stories"])
    payload = json.dumps(data, ensure_ascii=False, separators=(",", ":")).replace("<", r"\u003c")
    page = template.replace("/* SCRIPT */", (assets/"review.js").read_text(encoding="utf-8"))
    page = page.replace("/* STYLE */", (assets/"review.css").read_text(encoding="utf-8"))
    page = page.replace("<!-- DATA -->", payload).replace("<!-- SUMMARY -->", summary)
    with output.open("x", encoding="utf-8", newline="\n") as out:
        out.write(page)


def main(args):
    mode, *rest = args
    if mode == "scan":
        base, head, folder = rest
        return scan(base, head, Path(folder))
    require(mode in ("check", "render"), "Use scan, check or render")
    work = Path(rest[0])
    plan = json.loads((work/"plan.json").read_text(encoding="utf-8-sig"))
    commits = (work/"index.txt").read_text(encoding="utf-8").splitlines()[:2]
    data = collect(*commits)
    # Git attributes and path ordering can change numeric references even at fixed SHAs.
    for name, content in documents(data).items():
        if name != "ranges.txt" or (work/name).exists():
            require(content == (work/name).read_bytes(),
                    f"Inventory changed: {name}. Scan into a fresh directory and rebuild the plan there.")
    compile_plan(data, plan)
    if mode == "render":
        render(data, Path(rest[1]))


if __name__ == "__main__":
    try:
        main(sys.argv[1:])
    except (ValueError, KeyError, TypeError, IndexError, OSError, subprocess.CalledProcessError) as error:
        sys.exit(f"Review error: {error}")
