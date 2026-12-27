#!/bin/zsh
# Install one validated local release, including candidates promoted after visual QA.
set -euo pipefail
repo="${0:A:h:h}"
archive="${1:A}"
[[ -f "$archive" && "$archive" == "$repo/builds/"* ]] || {
  print -u2 "Expected a local release ZIP under builds/"
  exit 1
}
python3 - "$archive" "$repo/builds" "$repo/config/rc003-signing.sha1" <<'PY'
import ctypes
import os
from pathlib import Path
import plistlib
import subprocess
import sys
import tempfile
import time

target = Path("/Applications/回声盒.app")
identifier = "local.xiaomi.bluetoothremote"

fingerprint = Path(sys.argv[3]).read_text().strip()
if len(fingerprint) != 40 or any(c not in "0123456789ABCDEF" for c in fingerprint):
    raise ValueError("Invalid RC003 signing certificate fingerprint")
requirement = f'identifier "{identifier}" and certificate leaf = H"{fingerprint}"'

def verify(app, *, allow_legacy=False):
    if app.is_symlink() or not app.is_dir():
        raise ValueError(f"Unexpected installation path: {app}")
    with (app / "Contents/Info.plist").open("rb") as stream:
        info = plistlib.load(stream)
    if info["CFBundleIdentifier"] != identifier or info["CFBundleExecutable"] != "RemoteMic":
        raise ValueError(f"Unexpected app at {app}")
    # Only the already installed pre-migration app can have an ad hoc signature.
    flags = [] if allow_legacy and int(info["CFBundleVersion"]) < 23 else ["-R=" + requirement]
    subprocess.run(["/usr/bin/codesign", "--verify", "--deep", "--strict", *flags, app], check=True)
    return info["CFBundleShortVersionString"], int(info["CFBundleVersion"])

def prune_archives(root, installed_archive, current_build):
    """Only rotate verified local app archives after a successful installation."""
    import re
    import zipfile
    archives = {}
    for directory in root.iterdir():
        if directory.is_symlink() or not directory.is_dir():
            continue
        match = re.fullmatch(r'(\d+\.\d+\.\d+)(?:-build(\d+))?', directory.name)
        if not match:
            continue
        packages = list(directory.glob('*.zip'))
        if not packages:
            continue
        if len(packages) != 1 or packages[0].is_symlink():
            raise ValueError(f"Ambiguous archive: {directory}")
        package = packages[0]
        with zipfile.ZipFile(package) as z:
            plists = [p for p in z.namelist() if p.endswith('.app/Contents/Info.plist') and p.count('/') == 2]
            if len(plists) != 1:
                raise ValueError(f"Unexpected archive: {package}")
            info = plistlib.loads(z.read(plists[0]))
        number = int(info["CFBundleVersion"])
        if (info.get("CFBundleIdentifier") != identifier or info.get("CFBundleExecutable") != "RemoteMic"
                or info.get("CFBundleShortVersionString") != match[1]
                or (match[2] and int(match[2]) != number) or number in archives):
            raise ValueError(f"Unexpected archive identity: {package}")
        archives[number] = package
    if archives.get(current_build) != installed_archive or max(archives) != current_build:
        raise ValueError("Installed archive is not the newest numbered build, keeping all archives")
    numbers = sorted(archives, reverse=True)
    if len(numbers) <= 4:
        return
    # A valid ZIP checksum alone cannot identify an intact, signed build.
    # Validate every archive, including the ones about to be retired, before
    # deleting anything. An interrupted check must leave the full set intact.
    for number in numbers:
        package = archives[number]
        with tempfile.TemporaryDirectory(prefix="rc003-verify-") as staging:
            subprocess.run(["/usr/bin/ditto", "-x", "-k", "--norsrc", "--noextattr",
                            "--noacl", package, staging], check=True)
            version, verified_build = verify(Path(staging) / target.name)
            if number != verified_build or version != package.parent.name.split("-")[0]:
                raise ValueError(f"Unexpected signed archive: {package}")
    for number in numbers[4:]:
        package = archives[number]
        directory = package.parent
        print(f"Retiring Build {number}: {directory.name}")
        package.unlink()
        for name in ("RC003-Pro.usdz", ".DS_Store"):
            extra = directory / name
            if extra.is_file() and not extra.is_symlink():
                extra.unlink()
        if not any(directory.iterdir()):
            directory.rmdir()

def swap(a, b):
    # macOS RENAME_SWAP exchanges complete bundles on the same volume.
    rename = ctypes.CDLL(None, use_errno=True).renamex_np
    if rename(os.fsencode(a), os.fsencode(b), 2) != 0:
        code = ctypes.get_errno()
        raise OSError(code, os.strerror(code))

def quit_installed():
    script = """
    ObjC.import('AppKit')
    const apps = $.NSRunningApplication.runningApplicationsWithBundleIdentifier('local.xiaomi.bluetoothremote')
    const pids = []
    for (let i = 0; i < apps.count; i++) {
        const app = apps.objectAtIndex(i)
        if (ObjC.unwrap(app.bundleURL.path) !== '/Applications/回声盒.app') continue
        pids.push(app.processIdentifier)
        if (!app.terminate) throw Error('回声盒无法正常退出')
    }
    pids.join(' ')
    """
    # JXA can retain stale NSRunningApplication state while waiting for termination.
    output = subprocess.check_output(["/usr/bin/osascript", "-l", "JavaScript", "-e", script],
                                     text=True)
    for pid in map(int, output.split()):
        for _ in range(100):
            try:
                os.kill(pid, 0)  # Existence check only, no signal is sent.
            except ProcessLookupError:
                break
            time.sleep(0.1)
        else:
            raise RuntimeError("回声盒仍在运行，已保留当前版本")
    return bool(output.strip())

with tempfile.TemporaryDirectory(prefix=".rc003-", dir=target.parent) as staging:
    subprocess.run(["/usr/bin/ditto", "-x", "-k", "--norsrc", "--noextattr", "--noacl",
                    sys.argv[1], staging], check=True)
    candidate = Path(staging) / target.name
    version, build = verify(candidate)
    installed = os.path.lexists(target)
    restart = False
    if installed:
        previous = verify(target, allow_legacy=True)
        if previous[1] > build:
            raise ValueError("目标版本较旧，已取消自动降级")
        restart = quit_installed()
    try:
        if installed:
            swap(candidate, target)
        else:
            candidate.rename(target)
        try:
            if verify(target) != (version, build):
                raise ValueError("安装后版本不匹配")
        except BaseException:
            if installed:
                swap(candidate, target)
            else:
                target.rename(candidate)
            raise
    finally:
        if restart:
            subprocess.run(["/usr/bin/open", target], check=True)
    print(f"Installed {target} {version} (Build {build})")

prune_archives(Path(sys.argv[2]), Path(sys.argv[1]), build)
PY
