"""mocha_update.py - `mocha update` and the once-a-day "new version available" notice.
   python mocha_update.py update    pull the latest compiler (git pull --ff-only)
   python mocha_update.py check     print a one-line notice if origin has a newer commit"""
import os, subprocess, sys, time

HERE  = os.path.dirname(os.path.abspath(__file__))
STAMP = os.path.join(HERE, ".mocha_update_check")
DAY   = 24 * 3600

def git(*args, timeout=None):
    env = dict(os.environ, GIT_TERMINAL_PROMPT="0")      # never hang on a password prompt
    try:
        r = subprocess.run(["git", "-C", HERE, *args], capture_output=True, text=True,
                           encoding="utf-8", timeout=timeout, env=env)
        return r.returncode, r.stdout.strip(), r.stderr.strip()
    except FileNotFoundError:
        return 127, "", "git is not installed"
    except subprocess.TimeoutExpired:
        return 124, "", "timed out"

def touch_stamp():
    try:
        with open(STAMP, "w") as f:
            f.write(str(int(time.time())))
    except OSError:
        pass

import json, tempfile, urllib.request

REPO_API     = "https://api.github.com/repos/shivjain123/My_lang_Mocha/releases?per_page=20"
INSTALL_INFO = os.path.join(HERE, "install_info.json")


def install_info():
    """The installer writes install_info.json next to this file: {"type": "installer", "version": "1.9.0"}.
    Returns that dict, or None for a git clone."""
    try:
        with open(INSTALL_INFO, encoding="utf-8") as f:
            info = json.load(f)
        return info if info.get("type") == "installer" else None
    except (OSError, ValueError):
        return None


def version_tuple(tag):
    """'v1.9.0' -> (1, 9, 0); None if it is not a version."""
    try:
        return tuple(int(p) for p in tag.lstrip("vV").split("."))
    except ValueError:
        return None


def latest_release(timeout=3):
    """(tag, installer url) of the newest release tagged vX.Y.Z that has a Mocha-Setup.exe, or None.
    Releases with other tags (like the Zig toolchain one) are skipped."""
    try:
        req = urllib.request.Request(REPO_API, headers={"User-Agent": "mocha-update",
                                                        "Accept": "application/vnd.github+json"})
        with urllib.request.urlopen(req, timeout=timeout) as r:
            releases = json.load(r)
    except Exception:
        return None
    for rel in releases:                  # GitHub lists the newest first
        tag = rel.get("tag_name", "")
        if rel.get("draft") or rel.get("prerelease") or version_tuple(tag) is None:
            continue
        for asset in rel.get("assets", []):
            if asset.get("name") == "Mocha-Setup.exe":
                return tag, asset.get("browser_download_url")
    return None

def check():
    """At most once a day: say so if origin has a commit we don't have. Never raises, waits at most 3 s."""
    try:
        if os.environ.get("MOCHA_NO_UPDATE_CHECK"):
            return
        if os.path.exists(STAMP) and time.time() - os.path.getmtime(STAMP) < DAY:
            return
        touch_stamp()                      # counts even when offline, so an offline user waits once a day at most
        info = install_info()
        if info is not None:               # installed from the installer: compare with the newest GitHub release
            latest = latest_release()
            have = version_tuple(info.get("version", ""))
            if latest and have and version_tuple(latest[0]) > have: # type: ignore
                print("  🔔 A new Mocha version is available. Run: mocha update")
            return
        code, branch, _ = git("branch", "--show-current")
        if code != 0 or not branch:
            return
        code, out, _ = git("ls-remote", "origin", f"refs/heads/{branch}", timeout=3)
        if code != 0 or not out:
            return
        remote = out.split()[0]
        code, _, _ = git("merge-base", "--is-ancestor", remote, "HEAD")
        if code != 0:                      # remote commit is not in our history: there is something new
            print("  🔔 A new Mocha version is available. Run: mocha update")
    except Exception:
        pass

def update_installer(info):
    """mocha update for an install made by the installer: fetch the newest Mocha-Setup.exe and run it."""
    if sys.platform != "win32":
        print("  ❌ Updating from an installer is only supported on Windows.")
        return 1
    print("  🔎 Checking GitHub for a newer release...")
    latest = latest_release(timeout=15)
    if latest is None:
        print("  ❌ Could not reach GitHub, or no release has a Mocha-Setup.exe. Try again later.")
        return 1
    tag, url = latest
    have, new = version_tuple(info.get("version", "")), version_tuple(tag)
    if have is not None and new is not None and new <= have:
        touch_stamp()
        print(f"  ✅ Already up to date ({info.get('version')}).")
        return 0
    print(f"  ⬇️  Downloading Mocha {tag.lstrip('vV')}...")
    dest = os.path.join(tempfile.mkdtemp(prefix="mocha-update-"), "Mocha-Setup.exe")
    try:
        req = urllib.request.Request(url, headers={"User-Agent": "mocha-update"})
        with urllib.request.urlopen(req, timeout=60) as r, open(dest, "wb") as f:
            while True:
                chunk = r.read(1 << 20)
                if not chunk:
                    break
                f.write(chunk)
        with open(dest, "rb") as f:
            if f.read(2) != b"MZ":                      # every Windows program starts with MZ
                raise ValueError("the downloaded file is not a Windows program")
    except Exception as e:
        print(f"  ❌ Download failed: {e}")
        return 1
    touch_stamp()
    print("  🚀 Starting the installer. Mocha closes now so its files can be replaced.")
    print("     Wait for the installer window to finish, then open a new terminal.")
    # detached, so it keeps running after this process (and the mocha command that started it) ends
    subprocess.Popen([dest, "/SILENT", "/CLOSEAPPLICATIONS"],
                     creationflags=0x00000008 | 0x00000200, close_fds=True)
    return 0

def update():
    info = install_info()
    if info is not None:
        return update_installer(info)
    code, inside, _ = git("rev-parse", "--is-inside-work-tree")
    if code != 0 or inside != "true":
        print("  ❌ This Mocha install is not a git clone, so it can't update itself.")
        print("     Get the latest from https://github.com/shivjain123/My_lang_Mocha")
        return 1
    code, branch, _ = git("branch", "--show-current")
    if not branch:
        print("  ❌ Not on a branch (detached HEAD). Switch to a branch first.")
        return 1
    _, before, _ = git("rev-parse", "HEAD")
    print("  ⬇️  Updating Mocha...")
    code, out, err = git("pull", "--ff-only", "origin", branch, timeout=300)
    if code != 0:
        print("  ❌ Update failed:")
        print("     " + (err or out).replace("\n", "\n     "))
        print("     Your own commits on this branch, or edits to files this update also changes, block it.")
        print("     To drop your edits to a file and retry:  git checkout -- <file>")
        return 1
    touch_stamp()
    _, after, _ = git("rev-parse", "HEAD")
    if before == after:
        print("  ✅ Already up to date.")
    else:
        _, log, _ = git("log", "--format=%s", "-n", "10", f"{before}..{after}")
        print("  ✅ Updated. What's new:")
        for line in log.splitlines():
            print("     - " + (line if len(line) <= 100 else line[:97] + "..."))
        print("  🔧 Rebuilding libraries so they match the new compiler...")
        try:
            import mocha_libs
            if mocha_libs.rebuild() != 0:
                print("  ⚠️  Some libraries failed to build. Run `mocha libs` to see the details.")
        except Exception as e:
            print(f"  ⚠️  Could not rebuild libraries ({e}). Run `mocha libs` yourself.")
    return 0

if __name__ == "__main__":
    cmd = sys.argv[1] if len(sys.argv) > 1 else "update"
    if cmd == "check":
        check()
        sys.exit(0)
    sys.exit(update())