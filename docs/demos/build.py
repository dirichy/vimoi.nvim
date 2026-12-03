#!/usr/bin/env python3
"""Record the verified workflow demo, archive logs, and build local README previews."""
import argparse
import html
import json
import os
from pathlib import Path
import re
import shlex
import shutil
import subprocess
import sys
import tempfile

root = Path(__file__).resolve().parents[2]
parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument("demo", nargs="?", choices=["workflow"], default="workflow")
mode = parser.add_mutually_exclusive_group()
mode.add_argument("--check", action="store_true", help="check dependencies and isolated startup")
mode.add_argument("--readme-only", action="store_true", help="reuse media and rebuild local previews")
args = parser.parse_args()
output = root / "docs/demos/output"
output.mkdir(exist_ok=True)
tape = root / "docs/demos/workflow.tape"
result_path = output / "workflow.json"
log_path = output / "workflow.log"


def run(command, env=None):
    """Keep each stage's output, including failures, in the recording log."""
    with log_path.open("a") as log:
        log.write("$ " + shlex.join(map(str, command)) + "\n")
        log.flush()
        subprocess.run(command, cwd=root, env=env, stdout=log, stderr=subprocess.STDOUT, check=True)


if not args.readme_only:
    for tool in ["vhs", "ttyd", "ffmpeg", "ffprobe", "nvim", "chezmoi",
                 "stylua", "lua-language-server", "luacheck"]:
        if not shutil.which(tool):
            parser.error(f"install missing recording tool: {tool}")
    if not any(shutil.which(browser) for browser in ["chromium", "chromium-browser", "google-chrome", "google-chrome-stable"]):
        parser.error("install Chromium or Google Chrome for VHS")
    subprocess.run(["vhs", "validate", str(tape)], cwd=root, check=True)
    if not args.check:
        screenshots = set(re.findall(r"^Screenshot (.+)$", tape.read_text(), re.M))
        for path in output.glob("workflow*.png"):
            if str(path.relative_to(root)) not in screenshots:
                path.unlink()
        for extension in ["json", "png", "mp4", "webp", "gif", "log"]:
            (output / f"workflow.{extension}").unlink(missing_ok=True)
        (output / "workflow-logs.zip").unlink(missing_ok=True)
        (output / "font-coverage.json").unlink(missing_ok=True)
        log_path.touch()
    print("Checking workflow ..." if args.check else "Recording workflow ...", flush=True)
    try:
        with tempfile.TemporaryDirectory(prefix="vimoi-record-") as directory:
            state = Path(directory)
            logs = state / "logs"
            logs.mkdir()
            env = dict(os.environ, VIMOI_DEMO_RESULT=str(result_path), VIMOI_DEMO_LOG_DIR=str(logs))
            for kind in ["CONFIG", "STATE", "CACHE"]:
                env[f"XDG_{kind}_HOME"] = str(state / kind.lower())
            env["NVIM_LOG_FILE"] = str(logs / "nvim.log")
            startup = [
                "nvim", "--headless", "-n", "-i", "NONE", "-u", "docs/demos/init.lua", "-c",
                "lua vim.defer_fn(function() if vim.v.errmsg ~= '' then print(vim.v.errmsg); "
                "vim.cmd('cquit') end; vim.cmd('qa!') end, 1000)",
            ]
            if args.check:
                subprocess.run(startup, cwd=root, env=env, check=True)
                print("Checked workflow: dependencies and isolated startup", flush=True)
                sys.exit(0)
            try:
                run(startup, env)
                run(["vhs", "--quiet", str(tape.relative_to(root))], env)
            finally:
                # These files otherwise disappear with the isolated editor state.
                shutil.make_archive(str(output / "workflow-logs"), "zip", logs)
        evidence = json.loads(result_path.read_text()) if result_path.exists() else {}
        if not evidence.get("verified"):
            raise RuntimeError("playback verification failed: " + evidence.get("error", "verification did not run"))
        for name in ["workflow-choice-one.png", "workflow.mp4"]:
            path = output / name
            if not path.is_file() or not path.stat().st_size:
                raise RuntimeError(f"missing {name} output")
        run([
            "ffmpeg", "-hide_banner", "-loglevel", "error", "-y", "-i", str(output / "workflow.mp4"),
            "-vf", "fps=20,scale=1920:-1:flags=lanczos", "-c:v", "libwebp_anim",
            "-lossless", "0", "-quality", "80", "-compression_level", "4", "-loop", "0", "-an",
            str(output / "workflow.webp"),
        ])
        metadata = json.loads(subprocess.check_output([
            "ffprobe", "-v", "error", "-show_entries",
            "stream=codec_name,width,height,r_frame_rate:format=duration", "-of", "json",
            str(output / "workflow.mp4"),
        ], text=True))
        video = metadata["streams"][0]
        settings = dict(re.findall(r"^Set (Width|Height) (\d+)$", (root / "docs/demos/common/settings.tape").read_text(), re.M))
        if (video["width"], video["height"]) != (int(settings["Width"]), int(settings["Height"])):
            raise RuntimeError("encoded video dimensions do not match settings")
        evidence.update(video=video, duration_seconds=float(metadata["format"]["duration"]))
        result_path.write_text(json.dumps(evidence, ensure_ascii=False) + "\n")
        print("Verified workflow: WebP, MP4, screenshots, playback evidence and logs", flush=True)
    except (subprocess.CalledProcessError, RuntimeError, json.JSONDecodeError) as error:
        try:
            evidence = json.loads(result_path.read_text()) if result_path.exists() else {}
        except json.JSONDecodeError:
            evidence = {}
        evidence.update(verified=False, error=str(error))
        result_path.write_text(json.dumps(evidence, ensure_ascii=False) + "\n")
        raise SystemExit(f"{error}; inspect {log_path} and workflow-logs.zip") from error

release = "https://github.com/dirichy/vimoi.nvim/releases/download/demos/"
asset_pattern = re.compile(re.escape(release) + r"([\w-]+\.(?:webp|png|mp4|json|log|zip))")
readmes = {name: (root / name).read_text() for name in ["README.md", "README.zh-CN.md"]}
missing = sorted({name for text in readmes.values() for name in asset_pattern.findall(text)
                  if not (output / name).is_file()})
if missing:
    raise SystemExit("Missing local assets: " + ", ".join(missing) + "; run docs/demos/build.py first")
if not json.loads(result_path.read_text()).get("verified"):
    raise SystemExit("workflow has no successful playback evidence")
shutil.copyfile(output / "workflow-choice-one.png", output / "workflow.png")
(output / "index.html").write_text(
    '<!doctype html><html lang="en"><meta charset="utf-8"><meta name="viewport" content="width=device-width">'
    '<title>vimoi.nvim workflow</title><style>body{background:#1a1b26;color:#c0caf5;font:16px system-ui;'
    'margin:32px}video{width:100%;max-width:1280px}a{color:#7aa2f7}</style><h1>vimoi.nvim workflow</h1>'
    '<video controls preload="none" poster="workflow.png" src="workflow.mp4"></video><p>'
    + " · ".join(f'<a href="{html.escape(name)}">{label}</a>' for name, label in [
        ("workflow.webp", "Animated WebP"), ("workflow.mp4", "MP4"), ("workflow.json", "Playback evidence"),
        ("workflow.log", "Build log"), ("workflow-logs.zip", "Editor logs"),
    ]) + "</p></html>\n"
)
for name, text in readmes.items():
    text = asset_pattern.sub(r"docs/demos/output/\1", text)
    for original in readmes:
        text = text.replace(f"]({original})", f"]({original.removesuffix('.md')}.local.md)")
    note = ("> 自动生成的本地预览；请编辑 README.zh-CN.md 后重新生成。[本地演示](docs/demos/output/index.html)。"
            if name == "README.zh-CN.md" else
            "> Generated local preview; edit README.md and regenerate. [Local demo](docs/demos/output/index.html).")
    title, body = text.split("\n", 1)
    destination = root / (name.removesuffix(".md") + ".local.md")
    destination.write_text(title + "\n\n" + note + "\n" + body)
    print(f"Local README: {destination}")
print(f"Gallery: {output / 'index.html'}")
