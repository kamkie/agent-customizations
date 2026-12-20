"""Local test evidence to captioned MP4. Only rendering needs Pillow and FFmpeg."""
import argparse
import errno
import io
import json
import os
import re
import shutil
import subprocess
import sys
import tempfile
import zipfile
from pathlib import Path


def events(path):
    frame = 0
    with zipfile.ZipFile(path) as archive:
        for name in archive.namelist():
            if not name.endswith(".trace"):
                continue
            with archive.open(name) as stream:
                for line in stream:
                    event = json.loads(line)
                    kind = event["type"]
                    item = dict(member=name, page=event.get("pageId"))
                    if kind == "screencast-frame":
                        frame += 1
                        yield dict(item, frame=frame, time=event["timestamp"], resource=event["sha1"])
                    elif kind == "before":
                        yield dict(item, action=event.get("method"), time=event.get("startTime"),
                                   call=event.get("callId"))
                    elif kind == "after" and event.get("error"):
                        yield dict(item, failed=event.get("callId"), time=event.get("endTime"))


def required(obj, *fields):
    if not isinstance(obj, dict):
        raise ValueError("Use JSON objects for the story and each step")
    for key in fields:
        if not isinstance(obj.get(key), str) or not obj[key].strip():
            raise ValueError(f"Provide text for {key}")


def validate(story):
    required(story, "title", "mode", "run")
    mode = story["mode"]
    if mode not in ("demo", "failure", "diagnosis"):
        raise ValueError("Choose demo, failure or diagnosis")
    steps = story.get("steps")
    if not isinstance(steps, list) or not steps:
        raise ValueError("Provide at least one step")
    mismatch = {"demo": -1, "failure": len(steps)-1, "diagnosis": len(steps)-2}[mode]
    if mode == "diagnosis" and len(steps) < 2:
        raise ValueError("Include the mismatch before the diagnosis")
    for i, step in enumerate(steps):
        required(step, "source", "caption")
        if type(step.get("seconds", 5)) is not int or step.get("seconds", 5) <= 0:
            raise ValueError("Use positive whole seconds")
        if i == mismatch:
            required(step, "expected", "actual")
        elif "expected" in step or "actual" in step:
            raise ValueError("Place expected and actual on the mismatch step")
        if mode == "diagnosis" and i == len(steps)-1:
            required(step, "detail")
            if step.get("confidence") not in ("confirmed", "hypothesis", "unknown"):
                raise ValueError("State confidence in the diagnosis")
        elif "confidence" in step:
            raise ValueError("Place confidence on the diagnosis step")
        if "trace" in step or "frame" in step:
            required(step, "trace")
            if type(step.get("frame")) is not int or step["frame"] < 1 or "image" in step:
                raise ValueError("Select one numbered trace frame or image")
        if "image" in step:
            required(step, "image")
        if "focus" in step and not ("image" in step or "trace" in step):
            raise ValueError("Focus needs a captured frame")
        if "image" in step or "trace" in step:
            if "actual" in step or "detail" in step:
                raise ValueError("Give each comparison or detail card its own step")
        elif "actual" in step and "detail" in step:
            raise ValueError("Put detail on a separate step from the mismatch")
        if "detail" in step:
            required(step, "detail")


def timestamp(seconds):
    return f"{seconds//3600:02}:{seconds//60%60:02}:{seconds%60:02}"


def comparison(step):
    expected, actual = step["expected"], step["actual"]
    if expected != actual and " ".join(expected.split()) == " ".join(actual.split()):
        return repr(expected), repr(actual), True
    return expected, actual, False


def has_spacing(text):
    normalized = text.replace("\r\n", "\n").replace("\r", "\n")
    return any(line != " ".join(line.split()) for line in normalized.split("\n"))


def wrap_text(text, face, width, multiline=False, preserve=False):
    lines = []
    paragraphs = text.replace("\r\n", "\n").replace("\r", "\n").split("\n") if multiline else [text]
    for paragraph in paragraphs:
        tokens = re.findall(r"\s*\S+|\s+", paragraph) if preserve else paragraph.split()
        if not tokens:
            lines.append("")
            continue
        current = ""
        for token in tokens:
            candidate = (current + token) if preserve else (f"{current} {token}" if current else token)
            if current and face.getlength(candidate) > width:
                lines.append(current)
                current = token
            else:
                current = candidate
            while len(current) > 1 and face.getlength(current) > width:
                low, high = 1, len(current)
                while high - low > 1:
                    mid = (low + high) // 2
                    if face.getlength(current[:mid]) <= width:
                        low = mid
                    else:
                        high = mid
                lines.append(current[:low])
                current = current[low:]
        lines.append(current)
    return lines


def timeline(story):
    elapsed = 0
    notes = [f"# {story['title']}", story["run"], story["mode"]]
    cues = []
    for i, step in enumerate(story["steps"], 1):
        start = timestamp(elapsed)
        elapsed += step.get("seconds", 5)
        lines = [step["caption"]]
        values = comparison(step) if "actual" in step else None
        for field in ("expected", "actual", "confidence", "detail"):
            if field in step:
                value = values[0 if field == "expected" else 1] if values and field in ("expected", "actual") else step[field]
                lines.append(f"{field.title()}: {value}")
        notes.append(f"## {start} · {step['source']}\n\n" + "\n\n".join(lines))
        cues.append(f"{i}\n{start},000 --> {timestamp(elapsed)},000\n" + "\n".join(lines))
    return "\n\n".join(notes) + "\n", "\n\n".join(cues) + "\n"


def capture(base, step):
    from PIL import Image
    if "image" in step:
        path = base / step["image"]
        with Image.open(io.BytesIO(path.read_bytes())) as image:
            return image.convert("RGB")
    if "trace" in step:
        path = base / step["trace"]
        for item in events(path):
            if item.get("frame") == step["frame"]:
                with zipfile.ZipFile(path) as archive:
                    data = archive.read("resources/" + item["resource"])
                return Image.open(io.BytesIO(data)).convert("RGB")
        raise ValueError(f"Missing trace frame {step['frame']}")


def font(size, bold, text):
    from PIL import ImageFont
    candidates = [family + (weight if bold else "") + ".ttf" for family, weight in
                  [("segoeui", "b"), ("DejaVuSans", "-Bold"), ("Arial", " Bold")]]
    candidates += ["msyh.ttc", "YuGothM.ttc", "NotoSansCJK-Regular.ttc"]
    if os.getenv("EXPLAIN_TEST_FONT"):
        candidates.insert(0, os.environ["EXPLAIN_TEST_FONT"])
    non_ascii = {c for c in text if not c.isascii() and not c.isspace()}
    for name in candidates:
        try:
            face = ImageFont.truetype(name, size)
        except OSError:
            continue
        if non_ascii:
            missing = bytes(face.getmask("\U0010ffff"))
            if any(bytes(face.getmask(c)) == missing for c in non_ascii):
                continue
        return face
    raise ValueError(f"Set EXPLAIN_TEST_FONT to a font covering {text[:40]!r}")


def scene(story, index, base):
    from PIL import Image, ImageDraw, ImageOps
    canvas = Image.new("RGB", (1280, 720), "#101726")
    draw = ImageDraw.Draw(canvas)
    step = story["steps"][index]
    teal, red, muted = "#65e4c4", "#ff947f", "#aec2df"
    accent = red if "actual" in step else "#fad37c" if "confidence" in step else teal

    def label(box, text, size, color="white", bold=False, multiline=False, preserve=False):
        x, y, w, h = box
        for points in range(size, 16, -2):
            face = font(points, bold, text)
            block = "\n".join(wrap_text(text, face, w, multiline=multiline, preserve=preserve))
            left, top, right, bottom = draw.multiline_textbbox((0, 0), block, font=face)
            if right-left <= w and bottom-top <= h:
                draw.multiline_text((x-left, y-top+(h-bottom+top)//2), block, font=face, fill=color)
                return
        raise ValueError(f"Shorten scene {index+1} text: {text[:40]}")

    count = len(story["steps"])
    label((50, 20, 200, 46), story["mode"].upper(), 22, accent, True)
    label((260, 20, 850, 46), story["title"], 28, bold=True)
    label((1150, 20, 100, 46), f"{index+1:02} / {count:02}", 20, muted)
    draw.rounded_rectangle((50, 82, 1230, 520), radius=20, fill="#1c293f")
    image = capture(base, step)
    if image:
        if "focus" in step:
            x, y, w, h = step["focus"]
            if not (0 <= x < x+w <= image.width and 0 <= y < y+h <= image.height):
                raise ValueError("Focus outside capture")
            ImageDraw.Draw(image).rectangle((x, y, x+w-1, y+h-1), outline="#ed386b", width=5)
        image = ImageOps.contain(image, (1140, 408))
        canvas.paste(image, ((1280-image.width)//2, 301-image.height//2))
    if "actual" in step and not image:
        expected, actual, escaped = comparison(step)
        for pos, title, value, color in [(95, "EXPECTED", expected, teal), (690, "ACTUAL", actual, red)]:
            label((pos, 165, 490, 38), title, 23, color, True)
            label((pos, 220, 490, 185), value, 46, bold=True, multiline=True, preserve=escaped or has_spacing(value))
        draw.line((640, 142, 640, 455), "#475877", 2)
    elif not image:
        detail = step.get("detail", step["caption"])
        label((100, 145, 1080, 46), step.get("confidence", "Observation").upper(), 24, accent, True)
        label((100, 203, 1080, 230), detail, 50, bold=True, multiline=True, preserve=has_spacing(detail))
    label((50, 535, 1180, 81), step["caption"], 34, bold=True)
    label((50, 632, 575, 50), story["run"], 20, muted)
    label((650, 632, 580, 50), step["source"], 20, muted)
    return canvas


def render(path, output):
    story = json.loads(path.read_text(encoding="utf-8-sig"))
    validate(story)
    if output.exists():
        raise FileExistsError(output)
    output.parent.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(dir=output.parent) as temp:
        staged = Path(temp)/"movie"
        encode(story, path.parent, staged)
        staged.rename(output)


def encode(story, base, output):
    try:
        from imageio_ffmpeg import get_ffmpeg_exe
        executable = get_ffmpeg_exe()
    except (ImportError, RuntimeError):
        executable = shutil.which("ffmpeg")
        if not executable:
            raise ValueError("Install imageio-ffmpeg or FFmpeg with libx264") from None
    output.mkdir(parents=True)
    notes, cues = timeline(story)
    command = [executable, "-loglevel", "error", "-f", "rawvideo", "-pix_fmt", "rgb24",
               "-s", "1280x720", "-r", "6", "-i", "pipe:0", "-r", "24", "-c:v",
               "libx264", "-pix_fmt", "yuv420p", "-movflags", "+faststart", str(output/"test.mp4")]
    total = sum(s.get("seconds", 5) for s in story["steps"]) * 6
    frame = 0
    with subprocess.Popen(command, stdin=subprocess.PIPE) as encoder:
        for i, step in enumerate(story["steps"]):
            canvas = scene(story, i, base)
            for _ in range(step.get("seconds", 5) * 6):
                frame += 1
                canvas.paste("#65e4c4", (0, 713, round(1280*frame/total), 720))
                try:
                    encoder.stdin.write(canvas.tobytes())
                except OSError as error:
                    if error.errno not in (errno.EPIPE, errno.EINVAL):
                        raise
                    raise ValueError(f"FFmpeg stopped with exit code {encoder.wait()}") from None
        try:
            encoder.stdin.close()
        except OSError as error:
            if error.errno not in (errno.EPIPE, errno.EINVAL):
                raise
            raise ValueError(f"FFmpeg stopped with exit code {encoder.wait()}") from None
        if encoder.wait():
            raise ValueError(f"FFmpeg stopped with exit code {encoder.returncode}")
    (output/"timeline.md").write_text(notes, encoding="utf-8")
    (output/"captions.srt").write_text(cues, encoding="utf-8")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    commands = parser.add_subparsers(dest="action", required=True)
    commands.add_parser("inspect").add_argument("trace", type=Path)
    movie = commands.add_parser("render")
    movie.add_argument("story", type=Path)
    movie.add_argument("output", type=Path)
    args = parser.parse_args()
    if args.action == "inspect":
        for item in events(args.trace):
            print(json.dumps(item))
    else:
        render(args.story, args.output)


if __name__ == "__main__":
    try:
        main()
    except (OSError, ImportError, ValueError, KeyError, TypeError, AttributeError, zipfile.BadZipFile) as error:
        sys.exit(f"explain-test: {error}")
