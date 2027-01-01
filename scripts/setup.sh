#!/usr/bin/env bash
# Gets what the app is built with: Blood 0.0.28, and on Linux what its `ui` package links with.
#
#   scripts/setup.sh [folder]    # ~/.local/blood when no folder is given
#
# Works on macOS with Apple silicon, Ubuntu 24.04 or newer, and Windows (Git Bash, with LLVM).
# A Mac needs Xcode's command line tools as well.
set -euo pipefail

version=0.0.28
wgpu=v29.0.1.1
to="${1:-$HOME/.local/blood}"
while [ "$to" != "/" ] && [ "${to%/}" != "$to" ]; do to="${to%/}"; done
if [ -z "$to" ] || [ "$to" = "/" ] || [ "$to" = "." ] || [ "$to" = ".." ]; then
  echo "setup.sh: refusing to install into '$to'" >&2
  exit 1
fi
if [ -L "$to" ]; then
  echo "setup.sh: refusing to replace symlink at $to" >&2
  exit 1
fi
if [ -e "$to" ] && [ ! -d "$to" ]; then
  echo "setup.sh: $to exists and is not a directory" >&2
  exit 1
fi

work="$(mktemp -d)"
stage=""
backup=""
cleanup() {
  rm -rf "$work"
  if [ -n "$stage" ]; then rm -rf "$stage"; fi
  if [ -n "$backup" ]; then rm -rf "$backup"; fi
}
trap cleanup EXIT

get() { # address file sha256
  curl -fsSL --retry 3 -o "$2" "$1"
  if command -v sha256sum > /dev/null; then echo "$3  $2" | sha256sum -c - > /dev/null; else echo "$3  $2" | shasum -a 256 -c - > /dev/null; fi
}
# Later steps of a workflow see these. A person is told them.
use_path() { if [ -n "${GITHUB_PATH:-}" ]; then echo "$1" >> "$GITHUB_PATH"; else echo "Add to PATH: $1"; fi; }
use_env() { if [ -n "${GITHUB_ENV:-}" ]; then echo "$1=$2" >> "$GITHUB_ENV"; else echo "Set: $1=$2"; fi; }

case "$(uname -s)/$(uname -m)" in
  Darwin/arm64) file="blood-$version-macos-arm64.tar.gz" sum=67037f4b13d6e8eacfd9f320dac2a02f9f6fe393263bed06d02ba281db2d9ee1 bin_rel="blood" store_rel="std-store" ;;
  Linux/x86_64) file="blood-$version-linux-x86_64.tar.gz" sum=6722f48ec0407017595c0539682077132385607710f1657e3766884a6483365b bin_rel="blood" store_rel="std-store" ;;
  Linux/aarch64) file="blood-$version-linux-arm64.tar.gz" sum=657610f36a2c0b04148a651f2f1308f58ef304e11f2991a4b7e0ad2207db1bce bin_rel="blood" store_rel="std-store" ;;
  MINGW*/x86_64 | MSYS*/x86_64) file="blood-$version-windows-x86_64.zip" sum=096ab95093b94792736121437f43f5eed7a240d14030196c126db79dd1f6aa0b bin_rel="bin/blood.exe" store_rel="share/blood/std-store" ;;
  *) echo "setup.sh: $(uname -s) on $(uname -m) isn't supported" >&2; exit 2 ;;
esac

has_blood() { # dir
  local dir="$1"
  local bin="$dir/$bin_rel"
  local store="$dir/$store_rel"
  [ -f "$bin" ] && [ -x "$bin" ] && [ -d "$store" ] && [ -n "$(ls -A "$store" 2>/dev/null)" ] || return 1
  local installed
  installed="$(BLOOD_TOOLCHAIN=local "$bin" --version 2>/dev/null || true)"
  case "$installed" in
    "blood $version"|"blood $version "*) return 0 ;;
    *) return 1 ;;
  esac
}

if has_blood "$to"; then
  echo "Blood $version is already in $to"
else
  get "https://github.com/anomalyco/blood/releases/download/v$version/$file" "$work/$file" "$sum"
  parent="$(dirname "$to")"
  mkdir -p "$parent"
  stage="$(mktemp -d "$parent/.blood-stage.XXXXXX")"
  chmod 755 "$stage"
  case "$file" in
    *.zip) /c/Windows/System32/tar.exe -xf "$(cygpath -w "$work/$file")" -C "$(cygpath -w "$stage")" ;; # Git Bash has no unzip
    *) tar -xzf "$work/$file" -C "$stage" ;;
  esac
  if ! has_blood "$stage"; then
    echo "setup.sh: downloaded archive did not contain Blood $version ($bin_rel and $store_rel)" >&2
    exit 1
  fi
  if [ -e "$to" ]; then
    backup="$(mktemp -d "$parent/.blood-old.XXXXXX")"
    mv "$to" "$backup/old"
    if ! mv "$stage" "$to"; then
      mv "$backup/old" "$to" 2>/dev/null || true
      echo "setup.sh: failed to move Blood $version into $to" >&2
      exit 1
    fi
    stage=""
    rm -rf "$backup"
    backup=""
  else
    mv "$stage" "$to"
    stage=""
  fi
fi

case "$(uname -s)" in
  Darwin) use_path "$to" ;;
  Linux)
    use_path "$to"
    sudo apt-get update -q
    sudo apt-get install -qy --no-install-recommends clang-19 lld-19 pkg-config unzip libwayland-dev libxkbcommon-dev libxcb1-dev \
      libxcb-randr0-dev libfreetype-dev libharfbuzz-dev libfontconfig-dev libdbus-1-dev
    use_env BLOOD_CC /usr/bin/clang-19
    # Only the static library, so that the app carries it.
    case "$(uname -m)" in
      x86_64) sum=95a4d90c071005a98d03eab348beaa6b07e16eb00d1dcdb9f8348f75eb97ec5a ;;
      aarch64) sum=015fcdf1dbae82e614a783cc38017e5399ae0927a889fe9b69c9b664bc61b47a ;;
    esac
    get "https://github.com/gfx-rs/wgpu-native/releases/download/$wgpu/wgpu-linux-$(uname -m)-release.zip" "$work/wgpu.zip" "$sum"
    unzip -q "$work/wgpu.zip" -d "$work/wgpu"
    sudo mkdir -p /usr/local/include /usr/local/lib
    sudo cp -r "$work/wgpu/include/webgpu" /usr/local/include/
    sudo cp "$work/wgpu/lib/libwgpu_native.a" /usr/local/lib/
    ;;
  *)
    use_path "$(cygpath -w "$to/bin")"
    llvm="/c/Program Files/LLVM/bin"
    [ -x "$llvm/clang.exe" ] && [ -x "$llvm/lld-link.exe" ] || { echo "setup.sh: LLVM isn't in C:\\Program Files\\LLVM. Get it with: winget install LLVM.LLVM" >&2; exit 1; }
    use_path "$(cygpath -w "$llvm")"
    use_env BLOOD_CC "$(cygpath -w "$llvm/clang.exe")"
    ;;
esac
