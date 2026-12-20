"""Record one simulator, keeping only XCTest's foreground intervals."""
import json
import os
from pathlib import Path
import re
import signal
import subprocess as sp
import sys
import tempfile
import time


def device(destination):
    spec = dict(part.split("=", 1) for part in destination.split(","))
    devices = json.loads(sp.check_output(["xcrun", "simctl", "list", "devices", "available", "-j"]))["devices"]
    for runtime, entries in devices.items():
        for item in entries:
            if spec.get("id") == item["udid"] or (item["name"] == spec.get("name")
                    and runtime.endswith("iOS-" + spec.get("OS", "").replace(".", "-"))):
                return item["udid"]
    raise SystemExit("Specify an iOS Simulator destination by id or name and OS.")


def render(folder, spans, output):
    if not spans:
        raise SystemExit("No recorded test intervals. Check XCTest output.")
    clips = []
    for index, (start, end, name, scenario) in enumerate(spans, 1):
        title = re.sub(r"(?<=[a-z])(?=[A-Z])", " ", name[4:] if name.startswith("test") else name)
        detail = {"alarmVoice": "Spoken commands", "alarm": "Touch controls",
                  "timerEcho": "Simulated speech", "mapCity": "Helsinki", "mapEmpty": "No results",
                  "mapFailure": "Offline", "still": "Reduce Motion", "meter": "Playback",
                  "adviceError": "Fallback", "assisted": "Research"}.get(scenario, scenario)
        if scenario == "voiceCancel":
            part = sum(s[3] == scenario for s in spans[:index])
            detail = ["Idle", "Back to idle", "Go rest", "Go back to idling"][part-1] if part <= 4 else scenario
        label = f"{index:02}   /   {len(spans):02}      {title}    ·    {detail}"
        clip = folder / f"{index}.mp4"
        filters = []
        if scenario == "pixel-check":
            # The pure pixel test has no foreground app. Diagram its actual input.
            source = ["-f", "lavfi", "-i", "color=c=0x142444:s=1296x600:r=24:d=2"]
            filters = ["drawbox=83:44:1130:512:color=white:t=2"]
            for x, y in [(36,185), (776,185), (160,12), (160,363), (406,187)]:
                color = "0x67efbb" if x == 406 else "0xff8676"
                filters.append(f"drawbox={int(x*1296/812)-6}:{int(y*1.6)-6}:12:12:color={color}:t=fill")
            label = "Bezel pixel test inputs    /    Red outside safe area    ·    Green inside"
        else:
            # simctl emits variable-rate video. Seeking straight to a static
            # test can discard its only frame and show the next app launch.
            # Decode from before launch, duplicate held frames, then trim.
            seek = max(0, start - 6)
            duration = max(.15, end-start-.12)
            source = ["-noautorotate", "-ss", str(seek), "-i", str(folder/"raw.mov")]
            filters = ["fps=24:start_time=0", f"trim=start={start-seek}:duration={duration}",
                       "setpts=PTS-STARTPTS", "transpose=clock", "scale=1296:600", "setsar=1",
                       f"tpad=stop_mode=clone:stop_duration={max(.4,2.4-duration)}"]
        filters.extend(["pad=1296:672:0:72:color=0x0d192f",
                        f"drawtext=font=Helvetica:text='{label}':fontsize=25:fontcolor=white:x=34:y=23"])
        sp.run(["ffmpeg","-v","error",*source,"-vf",",".join(filters),"-an","-c:v","libx264",
                "-preset","veryfast","-crf","19","-pix_fmt","yuv420p",str(clip)],check=True)
        if clip.stat().st_size < 1000:
            raise SystemExit(f"Empty video for {name}")
        clips.append(f"file '{clip.name}'")
    manifest = folder / "list.txt"
    manifest.write_text("\n".join(clips))
    sp.run(["ffmpeg","-v","error","-f","concat","-i",str(manifest),"-c","copy",
            "-movflags","+faststart","-y",str(output)],check=True)
    print(f"Recorded {len(spans)} labeled segments in {output}")


def run(folder):
    destination = sys.argv[1]
    udid = device(destination)
    sp.run(["xcrun","simctl","bootstatus",udid,"-b"],check=True)
    recorder = sp.Popen(["xcrun","simctl","io",udid,"recordVideo","--codec=h264","--mask=ignored",
                         str(folder/"raw.mov")],stderr=sp.PIPE,text=True)
    spans = []
    active = None
    try:
        for line in recorder.stderr:
            if "Recording started" in line:
                origin = time.time()
                break
        else:
            raise SystemExit("Simulator recording failed")
        command = ["xcodebuild","-project","HeyMac.xcodeproj","-scheme","HeyMac","-destination",destination,
                   "-parallel-testing-enabled","NO","test",*sys.argv[2:]]
        with sp.Popen(command, stdout=sp.PIPE, stderr=sp.STDOUT, text=True) as tests:
            for line in tests.stdout:
                print(line,end="",flush=True)
                marker = re.search(r"HEYMAC_CLIP (\S+) ([0-9.]+)(?: (\w+) ([\w-]+))?",line)
                if marker:
                    action, stamp, name, scenario = marker.groups()
                    when = float(stamp) - origin
                    if action == "begin":
                        active = (when, name, scenario)
                    elif active:
                        start, name, scenario = active
                        spans.append((start,when,name,scenario))
                        active = None
            status = tests.wait()
    finally:
        if recorder.poll() is None:
            recorder.send_signal(signal.SIGINT)
        recorder.wait()
    output = Path(os.environ.get("TEST_VIDEO","TestRun.mp4")).resolve()
    render(folder, spans, output)
    return status


if __name__ == "__main__":
    with tempfile.TemporaryDirectory(prefix="heymac-video-") as directory:
        sys.exit(run(Path(directory)))
