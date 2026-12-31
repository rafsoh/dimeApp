#!/usr/bin/env python3
"""Takes the screenshots a pull request asks for in its description, and nothing else.

A pull request that wants screenshots of its feature lists them in a fenced block in its description:

    ```ci-screenshots
    1-budgets: -demoData varied
    2-new-expense: open dimeapp://newExpense
    ```

Each line is `name: launch arguments`. The app is relaunched with those arguments for every shot.
`open <url>` launches the app, then opens the link. `@record <seconds> <launch arguments>` records the screen
for that long instead, and saves each of the last bursts of change as a sheet of its frames, for an animation or
a flicker a screenshot misses (see video_frames.swift). `@uitest <test>` records a UI test as it runs, such as
`@uitest dimeUITests/ReorderUITests/testDraggingAGoal`, for a gesture that launch arguments can't do: it saves
sheets of its last bursts, and a full-size still for each `UITEST still <name> <unix time>` line the test prints,
as <name>-<still name>.png (see video_stills.swift). Lines starting with # are ignored.

A line such as `1-watch: @watch budget` captures the Watch companion on a watchOS simulator
using its debug preview data. Watch shots can be mixed with phone shots.

Other shots are taken on the first iPhone simulator, usually the iPhone Duo. A line `@also-iphone` takes every
shot a second time on a regular iPhone (SIM_OTHER_UDID), saved as `<name>-iphone.png`, to check a change
doesn't affect other devices. A line `@iphone-only` takes them on the regular iPhone alone, under their own names.
A line `@also-ipad` takes every shot again on an iPad (SIM_IPAD_UDID), in portrait, saved as `<name>-ipad.png`.
Add `@ipad-first` to take the iPad's shots before the iPhone's, for a change that's mostly about the iPad: a slow
simulator can use up the step's time, and the device that goes second is the one skipped.

The list lives only in the description, so it goes away with the pull request: nothing has to be
reverted after testing, and later runs never take another feature's screenshots. Launch arguments
that a feature adds only for its screenshots should be removed before merging, too.

Usage: pr_screenshots.py <path to .app> <output folder>
Needs PR_BODY, SIM_UDID and BUNDLE_ID in the environment. Arguments are passed straight to simctl,
never through a shell.
"""

import glob
import json
import os
import re
import shlex
import signal
import subprocess
import sys
import threading
import time

LAUNCH_WAIT = 8  # seconds for the app to settle before a screenshot
LINK_WAIT = 4


def simctl(*args, check=True, timeout=120):
    """A simctl command, given up on after `timeout` seconds so one stuck simulator can't hang the job."""
    try:
        return subprocess.run(["xcrun", "simctl", *args], capture_output=True, text=True, check=check, timeout=timeout)
    except subprocess.TimeoutExpired:
        print(f"simctl {' '.join(args[:2])} timed out after {timeout}s", flush=True)
        if check:
            raise
        return subprocess.CompletedProcess(args, 1, "", "timed out")


def install(device, app):
    """Installs the app, restarting the simulator once if the first try hangs, as it has on a freshly booted iPad."""
    if simctl("install", device, app, check=False, timeout=300).returncode == 0:
        return True
    simctl("shutdown", device, check=False)
    return boot(device) and simctl("install", device, app, check=False, timeout=300).returncode == 0


def boot(device):
    """Boots a simulator and waits for it, or returns False when it doesn't come up in time."""
    simctl("boot", device, check=False, timeout=300)
    return simctl("bootstatus", device, "-b", check=False, timeout=600).returncode == 0


def snap(udid, path):
    """Newer simulators list more than one display, and only one shows the app: keep the largest image."""
    result = simctl("io", udid, "screenshot", path, check=False)
    if result.returncode == 0:
        return

    best = None
    for display in re.findall(r"--display=(\d+)", result.stderr + result.stdout):
        candidate = f"{path[:-4]}-display{display}.png"
        if simctl("io", udid, "screenshot", f"--display={display}", candidate, check=False).returncode == 0:
            if best is None or os.path.getsize(candidate) > os.path.getsize(best):
                best = candidate

    for leftover in glob.glob(f"{path[:-4]}-display*.png"):
        if leftover != best:
            os.remove(leftover)
    if best:
        os.replace(best, path)


def report_crash(name, since):
    """Prints why the app crashed, if it did, so a shot of the Home Screen explains itself."""
    folder = os.path.expanduser("~/Library/Logs/DiagnosticReports")
    for path in glob.glob(os.path.join(folder, "dime-*.ips")):
        if os.path.getmtime(path) < since:
            continue
        try:
            report = json.loads(open(path, encoding="utf-8").read().split("\n", 1)[1])
            frames = report["threads"][report["faultingThread"]]["frames"][:14]
        except (ValueError, LookupError, TypeError) as error:
            print(f"{name}: the app crashed, but {path} can't be read: {error}", flush=True)
            continue
        print(f"{name}: THE APP CRASHED: {report.get('exception')} {report.get('asi')}", flush=True)
        for frame in frames:
            print(f"    {frame.get('symbol', '?')}", flush=True)


def record(device, bundle, name, seconds, args, out):
    """`name: @record <seconds> <launch arguments>` records the screen from launch for that long, then saves each of
    the last bursts of change as a sheet of its frames, <name>-burst<n>.png (see video_frames.swift)."""
    video = os.path.join(out, f"{name}.mp4")
    recorder = subprocess.Popen(
        ["xcrun", "simctl", "io", device, "recordVideo", "--codec=h264", "--force", video],
        stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True,
    )
    time.sleep(2)
    if recorder.poll() is not None:
        print(f"Recording {name} didn't start: {recorder.stderr.read().strip()}", flush=True)
        return

    simctl("launch", device, bundle, *args, check=False)
    time.sleep(seconds)
    recorder.send_signal(signal.SIGINT)
    try:
        recorder.wait(timeout=60)
    except subprocess.TimeoutExpired:
        recorder.kill()

    script = os.path.join(os.path.dirname(os.path.abspath(__file__)), "video_frames.swift")
    try:
        result = subprocess.run(["xcrun", "swift", script, video, os.path.join(out, name), "4"], capture_output=True, text=True, timeout=900)
        print(result.stdout + result.stderr[-3000:], flush=True)
    except subprocess.TimeoutExpired:
        print(f"Reading the frames of {name} timed out", flush=True)
    snap(device, os.path.join(out, f"{name}.png"))
    print(f"Recorded {name}", flush=True)


def start_recording(device, video):
    """Starts recording the screen. Returns the recorder and the time its video starts, or None if it didn't start."""
    recorder = subprocess.Popen(
        ["xcrun", "simctl", "io", device, "recordVideo", "--codec=h264", "--force", video],
        stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True,
    )
    started = {"at": time.time() + 1}
    seen = threading.Event()

    def watch():
        # simctl says when the first frame is being written; the video's time 0 is then.
        for line in recorder.stderr:
            if "Recording started" in line:
                started["at"] = time.time()
                seen.set()
                return

    threading.Thread(target=watch, daemon=True).start()
    seen.wait(timeout=10)
    time.sleep(0.5)
    if recorder.poll() is not None:
        return None, 0
    return recorder, started["at"]


def stop_recording(recorder):
    recorder.send_signal(signal.SIGINT)
    try:
        recorder.wait(timeout=60)
    except subprocess.TimeoutExpired:
        recorder.kill()


def contact_sheets(video, prefix, bursts):
    script = os.path.join(os.path.dirname(os.path.abspath(__file__)), "video_frames.swift")
    try:
        result = subprocess.run(["xcrun", "swift", script, video, prefix, str(bursts)], capture_output=True, text=True, timeout=900)
        print(result.stdout + result.stderr[-3000:], flush=True)
    except subprocess.TimeoutExpired:
        print(f"Reading the frames of {prefix} timed out", flush=True)


def record_uitest(device, name, test, out):
    """`name: @uitest <test>` records the UI test as it runs on this simulator (see the module's description)."""
    video = os.path.join(out, f"{name}.mp4")
    recorder, started = start_recording(device, video)
    if recorder is None:
        print(f"Recording {name} didn't start; running the test without it", flush=True)

    command = [
        "xcodebuild", "test-without-building",
        "-project", os.environ.get("PROJECT", "app/dime.xcodeproj"),
        "-scheme", os.environ.get("SCHEME", "dime"),
        "-destination", f"id={device}",
        "-derivedDataPath", os.environ.get("DERIVED_DATA", "build"),
        "-clonedSourcePackagesDirPath", ".spm",
        f"-only-testing:{test}",
        "CODE_SIGNING_ALLOWED=NO",
    ]
    try:
        result = subprocess.run(command, capture_output=True, text=True, timeout=600)
        log = result.stdout + result.stderr
    except subprocess.TimeoutExpired as error:
        log = (error.stdout or b"").decode(errors="replace") if isinstance(error.stdout, bytes) else (error.stdout or "")
        print(f"{test} timed out", flush=True)
    if recorder is not None:
        stop_recording(recorder)

    for line in log.splitlines():
        if re.search(r"error:|Test Case|\*\* TEST|UITEST ", line):
            print(line, flush=True)
    if recorder is None:
        return

    stills = []
    for match in re.finditer(r"UITEST still ([A-Za-z0-9._-]+) ([0-9.]+)", log):
        stills.append(f"{match.group(1)}={float(match.group(2)) - started:.2f}")
    if stills:
        script = os.path.join(os.path.dirname(os.path.abspath(__file__)), "video_stills.swift")
        try:
            result = subprocess.run(["xcrun", "swift", script, video, os.path.join(out, name), *stills], capture_output=True, text=True, timeout=600)
            print(result.stdout + result.stderr[-3000:], flush=True)
        except subprocess.TimeoutExpired:
            print(f"Saving the stills of {name} timed out", flush=True)

    contact_sheets(video, os.path.join(out, name), 4)
    print(f"Recorded {name}", flush=True)


def requested_shots(body):
    match = re.search(r"```ci-screenshots[ \t]*\r?\n(.*?)```", body, re.S)
    if not match:
        return []

    shots = []
    for line in match.group(1).splitlines():
        line = line.strip()
        if not line or line.startswith("#") or line.startswith("@"):
            continue
        name, _, rest = line.partition(":")
        name = re.sub(r"[^A-Za-z0-9._-]", "-", name.strip()) or f"shot-{len(shots) + 1}"
        shots.append((name, shlex.split(rest)))
    return shots


def watch_device():
    devices = json.loads(simctl("list", "devices", "available", "--json").stdout)["devices"]
    watches = []
    for runtime, entries in devices.items():
        version = re.search(r"\.watchOS-(\d+)-(\d+)", runtime)
        if version and int(version[1]) >= 10:
            for device in entries:
                watches.append((int(version[1]), int(version[2]), "46mm" in device["name"], device["udid"]))
    return max(watches)[-1] if watches else None


def watch_shots(app, shots, out):
    """Use the watch product embedded in the iOS simulator build, without pairing or real data."""
    simctl("shutdown", "all", check=False)
    device = watch_device()
    if not device:
        print("Installing the watchOS simulator runtime", flush=True)
        subprocess.run(["xcodebuild", "-downloadPlatform", "watchOS"], check=True, timeout=900)
        device = watch_device()
    if not device or not boot(device):
        raise RuntimeError("No usable watchOS simulator")
    watch_app = os.path.join(app, "Watch", "DimeWatch.app")
    if not os.path.isdir(watch_app):
        watch_app = os.path.join(os.path.dirname(os.path.dirname(app)), "Debug-watchsimulator", "DimeWatch.app")
    print(f"Installing {watch_app} on {device}", flush=True)
    simctl("install", device, watch_app)
    bundle = "com.rafaelsoh.dime.watchkitapp"
    for name, args in shots:
        simctl("terminate", device, bundle, check=False)
        simctl("launch", device, bundle, "-watchPreview", *args[1:])
        time.sleep(LAUNCH_WAIT)
        path = os.path.join(out, f"{name}.png")
        snap(device, path)
        print(f"Took {name} ({os.path.getsize(path)} bytes)", flush=True)
    simctl("shutdown", device, check=False)


def main():
    app, out = sys.argv[1], sys.argv[2]
    udid, bundle = os.environ["SIM_UDID"], os.environ["BUNDLE_ID"]

    shots = requested_shots(os.environ.get("PR_BODY", ""))
    if not shots:
        print("The pull request asks for no screenshots.")
        return

    os.makedirs(out, exist_ok=True)
    watch = [(name, args) for name, args in shots if args[:1] == ["@watch"]]
    if watch:
        watch_shots(app, watch, out)
        shots = [(name, args) for name, args in shots if args[:1] != ["@watch"]]
        if not shots:
            return
    devices = [(udid, "")]
    body = os.environ.get("PR_BODY", "")
    if re.search(r"^[ \t]*@iphone-only[ \t]*\r?$", body, re.M):
        other = os.environ.get("SIM_OTHER_UDID")
        if other:
            # Shut the first simulator down, if it's still running, so the runner only has one to start.
            simctl("shutdown", udid, check=False)
            if boot(other):
                devices = [(other, "")]
            else:
                print("The regular iPhone simulator didn't start; taking the shots on the first one instead.", flush=True)
                boot(udid)
        else:
            print("No regular iPhone simulator; taking the shots on the first one instead.")
    elif re.search(r"^[ \t]*@also-iphone[ \t]*\r?$", body, re.M):
        other = os.environ.get("SIM_OTHER_UDID")
        if other:
            devices.append((other, "-iphone"))
        else:
            print("No regular iPhone simulator to take the -iphone shots on.")

    if re.search(r"^[ \t]*@also-ipad[ \t]*\r?$", body, re.M):
        ipad = os.environ.get("SIM_IPAD_UDID")
        if ipad:
            if re.search(r"^[ \t]*@ipad-first[ \t]*\r?$", body, re.M):
                devices.insert(0, (ipad, "-ipad"))
            else:
                devices.append((ipad, "-ipad"))
        else:
            print("No iPad simulator to take the -ipad shots on.")

    started = time.monotonic()
    for index, (device, suffix) in enumerate(devices):
        if suffix == "-ipad" or index > 0:
            # Only one simulator at a time: with the Duo still running, booting the iPad beside it left the runner
            # unresponsive until the job's own time limit cancelled it, with no screenshots and no logs.
            simctl("shutdown", "all", check=False)
        # Shots are saved as they're taken, so this only stops a late, slow boot from using up the step's time.
        if index > 0 and time.monotonic() - started > 15 * 60:
            print(f"Not enough time left for the {suffix or 'first device'} shots; skipping them.", flush=True)
            continue
        if not boot(device):
            print(f"Simulator {device} didn't start; skipping its shots.", flush=True)
            continue
        if not install(device, app):
            print(f"Couldn't install the app on {device}; skipping its shots.", flush=True)
            simctl("shutdown", device, check=False)
            continue

        for name, args in shots:
            simctl("terminate", device, bundle, check=False)
            launched = time.time()

            if args[:1] == ["@uitest"] and len(args) > 1:
                record_uitest(device, name + suffix, args[1], out)
                continue

            if args[:1] == ["@record"] and len(args) > 1:
                record(device, bundle, name + suffix, float(args[1]), args[2:], out)
                continue

            if args[:1] == ["open"] and len(args) > 1:
                simctl("launch", device, bundle, check=False)
                time.sleep(LINK_WAIT)
                simctl("openurl", device, args[1], check=False)
            else:
                simctl("launch", device, bundle, *args, check=False)

            time.sleep(LAUNCH_WAIT)
            snap(device, os.path.join(out, f"{name}{suffix}.png"))
            print(f"Took {name}{suffix}", flush=True)
            report_crash(f"{name}{suffix}", launched)

        if device != udid or index < len(devices) - 1:
            simctl("shutdown", device, check=False)


if __name__ == "__main__":
    main()
