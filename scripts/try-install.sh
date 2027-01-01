#!/usr/bin/env bash
# Tries a build the way a person gets it: installs it with the real installer from a local copy of
# the release.smr.gg manifest and installers, takes pictures, lets it update itself while it is
# open, and removes it.
#
#   scripts/try-install.sh out 0.1.7 pictures [channel]
#
# `out` is what scripts/build.sh made. It installs into your own account, so it is for CI.
set -euo pipefail

out="$(cd "${1:?which build?}" && pwd)"
version=${2:?which version?}
mkdir -p "${3:?where do the pictures go?}"
pictures="$(cd "$3" && pwd)"
channel=${4:-stable}
[[ $channel =~ ^[a-z0-9]+(-[a-z0-9]+)*$ ]] || { echo "try-install.sh: invalid channel '$channel'" >&2; exit 2; }
cd "$(dirname "$0")/.."

port=8099
at="http://127.0.0.1:$port"
web="$(mktemp -d)"
python=python3; command -v python3 > /dev/null || python=python

write_manifest() { # version
  "$python" - "$out" "$web" "$at" "$channel" "$1" <<'PY'
import hashlib, json, os, pathlib, shutil, sys

out_dir = pathlib.Path(sys.argv[1])
web_dir = pathlib.Path(sys.argv[2])
base_url = sys.argv[3]
channel = sys.argv[4]
version = sys.argv[5]

target_map = {
    "patch-macos-arm64.tar.gz": "macos-arm64",
    "patch-macos-x64.tar.gz": "macos-x64",
    "patch-linux-x64.tar.gz": "linux-x64",
    "patch-linux-arm64.tar.gz": "linux-arm64",
    "patch-windows-x64.zip": "windows-x64",
}

targets = {}
for name, target in target_map.items():
    src = out_dir / name
    if not src.is_file():
        continue
    data = src.read_bytes()
    sha = hashlib.sha256(data).hexdigest()
    dst_dir = web_dir / "release" / "files" / sha
    dst_dir.mkdir(parents=True, exist_ok=True)
    dst = dst_dir / name
    if not dst.exists():
        shutil.copy2(src, dst)
    targets[target] = {
        "url": f"{base_url}/release/files/{sha}/{name}",
        "size": len(data),
        "sha256": sha,
    }

manifest = {
    "app": "patch",
    "artifact": "desktop",
    "channel": channel,
    "version": version,
    "published_at": "2026-12-30T00:00:00.000Z",
    "rollout_percent": 100,
    "required": False,
    "targets": targets,
}

desktop_dir = web_dir / "release" / "desktop"
desktop_dir.mkdir(parents=True, exist_ok=True)
tmp = desktop_dir / f".{channel}.json.tmp"
tmp.write_text(json.dumps(manifest, separators=(",", ":")), encoding="utf-8")
os.replace(tmp, desktop_dir / f"{channel}.json")
PY
}

write_installers() { # default_channel
  "$python" - "website/src/install" "$web" "$at" "$1" <<'PY'
import pathlib, sys

src_dir = pathlib.Path(sys.argv[1])
web_dir = pathlib.Path(sys.argv[2])
base_url = sys.argv[3]
default_channel = sys.argv[4]

sh = (src_dir / "install.sh").read_text(encoding="utf-8")
sh = sh.replace("https://patch.smr.gg", base_url).replace('channel="stable"', f'channel="{default_channel}"', 1)
(web_dir / "install.sh").write_text(sh, encoding="utf-8")

ps1 = (src_dir / "install.ps1").read_text(encoding="utf-8")
ps1 = ps1.replace("https://patch.smr.gg", base_url).replace("$channel = 'stable'", f"$channel = '{default_channel}'", 1)
(web_dir / "install.ps1").write_text(ps1, encoding="utf-8")
PY
}

write_manifest "$version"
write_installers "$channel"

"$python" - "$web" "$port" 2> "$web/log" <<'PY' &
import functools, hashlib, http.server, os, sys

web_dir = sys.argv[1]
port = int(sys.argv[2])

class EtagHandler(http.server.SimpleHTTPRequestHandler):
    def do_GET(self):
        path = self.translate_path(self.path)
        if os.path.isfile(path):
            with open(path, "rb") as f:
                data = f.read()
            etag = '"' + hashlib.sha256(data).hexdigest()[:16] + '"'
            if self.headers.get("If-None-Match") == etag:
                self.send_response(304)
                self.send_header("ETag", etag)
                self.end_headers()
                return
            self.send_response(200)
            self.send_header("Content-Type", self.guess_type(path))
            self.send_header("Content-Length", str(len(data)))
            self.send_header("ETag", etag)
            self.end_headers()
            self.wfile.write(data)
            return
        super().do_GET()

handler = functools.partial(EtagHandler, directory=web_dir)
http.server.ThreadingHTTPServer(("127.0.0.1", port), handler).serve_forever()
PY
server=$!
trap 'kill $server 2>/dev/null || true; rm -rf "$web"' EXIT
for _ in $(seq 50); do if curl -fsS "$at/release/desktop/$channel.json" > /dev/null 2>&1; then break; fi; sleep 0.2; done

case "$(uname -s)" in
  MINGW* | MSYS*)
    bin="$(cygpath -u "$LOCALAPPDATA")/Programs/Patch"
    exe=.exe
    install() { powershell -NoProfile -ExecutionPolicy Bypass -Command "irm $at/install.ps1 | iex"; }
    remove() { powershell -NoProfile -ExecutionPolicy Bypass -Command "& ([scriptblock]::Create((irm $at/install.ps1))) -Uninstall"; }
    native() { cygpath -w "$1"; }
    ;;
  *)
    bin="$HOME/.local/bin"
    exe=
    install() { curl -fsSL "$at/install.sh" | sh; }
    remove() { curl -fsSL "$at/install.sh" | sh -s -- --uninstall; }
    native() { echo "$1"; }
    ;;
esac

echo "--- install"
install
said="$("$bin/patch-gui$exe" --version | tr -d '\r')"
[ "$said" = "$version" ] || { echo "::error::patch-gui says it is '$said', not $version"; exit 1; }
echo "--- install over it"
install > /dev/null

check_linux_desktop() { # bin_dir data_dir
  local check_bin="$1"
  local check_data="$2"
  local icon="$check_data/icons/hicolor/scalable/apps/patch-gui.svg"
  local desktop="$check_data/applications/patch-gui.desktop"
  local expected_exec="${check_bin//\\/\\\\\\\\}"
  expected_exec="${expected_exec//\"/\\\\\"}"
  expected_exec="${expected_exec//\$/\\\\\$}"
  expected_exec="${expected_exec//\`/\\\\\`}"
  expected_exec="${expected_exec//%/%%}/patch-gui"
  local expected_exec_line="\"$expected_exec\""
  case "$check_bin/patch-gui" in
    *%*|*=*) expected_exec_line="/usr/bin/env \"$expected_exec\"" ;;
  esac
  local expected_icon="${icon//\\/\\\\}"

  [ -r "$icon" ] && [ -s "$icon" ] || { echo "::error::installed icon missing or unreadable at $icon"; return 1; }
  [ -r "$desktop" ] || { echo "::error::installed desktop entry missing at $desktop"; return 1; }
  if grep -qxF 'Icon=patch-gui' "$desktop"; then
    echo "::error::$desktop still uses bare Icon=patch-gui instead of an absolute path"
    return 1
  fi
  grep -qxF "Icon=$expected_icon" "$desktop" || { echo "::error::$desktop missing expected Icon=$expected_icon"; cat "$desktop"; return 1; }
  grep -qxF "Exec=$expected_exec_line" "$desktop" || { echo "::error::$desktop missing expected Exec=$expected_exec_line"; cat "$desktop"; return 1; }
  grep -qxF 'StartupWMClass=patch-gui' "$desktop" || { echo "::error::$desktop missing StartupWMClass=patch-gui"; cat "$desktop"; return 1; }
  if command -v desktop-file-validate > /dev/null 2>&1; then
    desktop-file-validate "$desktop" || { echo "::error::$desktop failed desktop-file-validate"; cat "$desktop"; return 1; }
  fi
  if command -v python3 > /dev/null 2>&1 && python3 -c "import gi; gi.require_version('Gio', '2.0')" > /dev/null 2>&1; then
    python3 - "$desktop" "$check_bin/patch-gui" <<'PY' || { echo "::error::$desktop failed GLib DesktopAppInfo check"; cat "$desktop"; return 1; }
import sys, gi
gi.require_version("Gio", "2.0")
from gi.repository import Gio
info = Gio.DesktopAppInfo.new_from_filename(sys.argv[1])
assert info is not None, "DesktopAppInfo.new_from_filename returned None"
PY
  fi
}

case "$(uname -s)/$(uname -m)" in
  Linux/*)
    data="${XDG_DATA_HOME:-$HOME/.local/share}"
    echo "--- linux desktop entry and icon"
    check_linux_desktop "$bin" "$data"

    echo "--- linux desktop entry escaping (spaces and %)"
    special_home="$web/My Home %1"
    special_data="$web/My Data %1"
    mkdir -p "$special_home" "$special_data"
    HOME="$special_home" XDG_DATA_HOME="$special_data" PATH="$special_home/.local/bin:$PATH" install > /dev/null
    check_linux_desktop "$special_home/.local/bin" "$special_data"
    if [ -e "$special_data/icons/hicolor/icon-theme.cache" ]; then
      echo "::error::install unexpectedly created icon-theme.cache"
      exit 1
    fi
    HOME="$special_home" XDG_DATA_HOME="$special_data" remove > /dev/null
    if [ -e "$special_home/.local/bin/patch-gui" ] || [ -e "$special_data/applications/patch-gui.desktop" ] || [ -e "$special_data/icons/hicolor/scalable/apps/patch-gui.svg" ]; then
      echo "::error::special-path uninstall left files behind"
      exit 1
    fi

    echo "--- linux install with unset SHELL"
    no_shell_home="$web/no-shell-home"
    mkdir -p "$no_shell_home"
    curl -fsSL "$at/install.sh" | env -u SHELL -u XDG_DATA_HOME HOME="$no_shell_home" sh > /dev/null || {
      echo "::error::install failed with SHELL unset"
      exit 1
    }
    [ -r "$no_shell_home/.profile" ] || { echo "::error::expected $no_shell_home/.profile to be created when SHELL is unset"; exit 1; }
    grep -qxF 'export PATH="$HOME/.local/bin:$PATH"' "$no_shell_home/.profile" || {
      echo "::error::$no_shell_home/.profile missing PATH export for \$HOME/.local/bin"
      cat "$no_shell_home/.profile"
      exit 1
    }
    check_linux_desktop "$no_shell_home/.local/bin" "$no_shell_home/.local/share"
    curl -fsSL "$at/install.sh" | env -u SHELL -u XDG_DATA_HOME HOME="$no_shell_home" sh -s -- --uninstall > /dev/null || {
      echo "::error::uninstall failed with SHELL unset"
      exit 1
    }
    if [ -e "$no_shell_home/.local/bin/patch-gui" ] || [ -e "$no_shell_home/.local/share/applications/patch-gui.desktop" ] || [ -e "$no_shell_home/.local/share/icons/hicolor/scalable/apps/patch-gui.svg" ]; then
      echo "::error::unset-SHELL uninstall left files behind"
      exit 1
    fi
    ;;
esac

echo "--- pictures"
shot() { # name address
  "$bin/patch-gui$exe" "$2" --shot "$(native "$pictures/$1.png")" --headless-daemon || { echo "::error::no picture of $2"; return 1; }
  [ -s "$pictures/$1.png" ]
}
shot code cli/cli &
code=$!
shot diff cli/cli/pull/9000/files
wait "$code"

echo "--- update while it is open"
# Serve stable-default installers here so preview builds must pass --channel / -Channel explicitly.
write_installers stable
next_version="${version%.*}.$((${version##*.} + 1))"
write_manifest "$next_version"
: > "$web/log"
file() { ls -Li "$bin/$1$exe" 2> /dev/null || true; }
gui="$(file patch-gui)"
PATCH_SITE="$at" "$bin/patch-gui$exe" cli/cli --headless-daemon &
app=$!
updated=0
for _ in $(seq 90); do
  if [ -n "$(file patch-gui)" ] && [ "$(file patch-gui)" != "$gui" ]; then updated=1; break; fi
  sleep 1
done
kill -0 "$app" 2> /dev/null || { echo "::error::it didn't stay open"; exit 1; }
if [ "$updated" = 0 ]; then
  echo "::error::it didn't update itself. What it asked for, and what the installer says:"
  cat "$web/log"
  install || true
  exit 1
fi
kill "$app" 2> /dev/null || true
wait "$app" 2> /dev/null || true
"$bin/patch-gui$exe" --version

echo "--- remove"
remove
if [ -e "$bin/patch-gui$exe" ]; then echo "::error::it is still there"; exit 1; fi
case "$(uname -s)/$(uname -m)" in
  Linux/*)
    if [ -e "$data/applications/patch-gui.desktop" ]; then echo "::error::patch-gui.desktop is still there"; exit 1; fi
    if [ -e "$data/icons/hicolor/scalable/apps/patch-gui.svg" ]; then echo "::error::patch-gui.svg is still there"; exit 1; fi
    ;;
esac
echo "All of it works."
