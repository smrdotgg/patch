#!/bin/sh
# Installs Patch on macOS and Linux, or updates it:
#
#   curl -fsSL https://patch.smr.gg/install.sh | sh
#
# Everything goes in your home folder, so it needs no password. To remove Patch:
#
#   curl -fsSL https://patch.smr.gg/install.sh | sh -s -- --uninstall
set -eu

site="https://patch.smr.gg"
channel="stable"

say() { [ "$quiet" = 1 ] || printf '%s\n' "$*"; }
fail() { printf 'Patch: %s\n' "$*" >&2; exit 1; }

desktop_icon_esc() {
  DESKTOP_VAL="$1" LC_ALL=C awk '
    BEGIN {
      s = ENVIRON["DESKTOP_VAL"]
      n = length(s)
      lead = 1
      trail = n
      while (lead <= n && substr(s, lead, 1) == " ") lead++
      while (trail >= lead && substr(s, trail, 1) == " ") trail--
      out = ""
      for (i = 1; i <= n; i++) {
        c = substr(s, i, 1)
        if (c == "\\") out = out "\\\\"
        else if (c == "\t") out = out "\\t"
        else if (c == "\r") out = out "\\r"
        else if (c == "\n") out = out "\\n"
        else if (c == " " && (i < lead || i > trail)) out = out "\\s"
        else out = out c
      }
      printf "%s", out
    }
  ' </dev/null
}

desktop_exec_esc() {
  DESKTOP_VAL="$1" LC_ALL=C awk '
    BEGIN {
      s = ENVIRON["DESKTOP_VAL"]
      n = length(s)
      out = ""
      for (i = 1; i <= n; i++) {
        c = substr(s, i, 1)
        if (c == "\\") out = out "\\\\\\\\"
        else if (c == "\"") out = out "\\\\\""
        else if (c == "$") out = out "\\\\$"
        else if (c == "`") out = out "\\\\`"
        else if (c == "%") out = out "%%"
        else if (c == "\t") out = out "\\t"
        else if (c == "\r") out = out "\\r"
        else if (c == "\n") out = out "\\n"
        else out = out c
      }
      printf "%s", out
    }
  ' </dev/null
}

refresh_desktop() {
  if [ -d "$data/icons/hicolor" ]; then
    touch "$data/icons/hicolor" >/dev/null 2>&1 || true
    if [ -f "$data/icons/hicolor/icon-theme.cache" ]; then
      if command -v gtk-update-icon-cache >/dev/null 2>&1; then
        gtk-update-icon-cache -f -t -q "$data/icons/hicolor" >/dev/null 2>&1 || true
      elif command -v gtk4-update-icon-cache >/dev/null 2>&1; then
        gtk4-update-icon-cache -f -t -q "$data/icons/hicolor" >/dev/null 2>&1 || true
      fi
    fi
  fi
  if [ -d "$data/applications" ] && command -v update-desktop-database >/dev/null 2>&1; then
    update-desktop-database -q "$data/applications" >/dev/null 2>&1 || true
  fi
  if command -v kbuildsycoca6 >/dev/null 2>&1; then
    kbuildsycoca6 >/dev/null 2>&1 || true
  elif command -v kbuildsycoca5 >/dev/null 2>&1; then
    kbuildsycoca5 >/dev/null 2>&1 || true
  fi
}

# All of it is in one function, so that half a download runs nothing.
main() {
  quiet=0
  remove=0
  expected_version=""
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --update) quiet=1 ;;
      --uninstall) remove=1 ;;
      --channel)
        shift
        [ "$#" -gt 0 ] || fail "--channel needs a channel name."
        channel="$1"
        ;;
      --channel=*) channel="${1#--channel=}" ;;
      --version)
        shift
        [ "$#" -gt 0 ] || fail "--version needs a version."
        expected_version="$1"
        ;;
      --version=*) expected_version="${1#--version=}" ;;
      *) fail "I don't know $1." ;;
    esac
    shift
  done

  case "$channel" in
    ""|-*|*-|*--*|*[!0123456789abcdefghijklmnopqrstuvwxyz-]*) fail "invalid channel: $channel" ;;
  esac

  [ -n "${HOME:-}" ] || fail "HOME is not set."
  bin="$HOME/.local/bin"
  case "${XDG_DATA_HOME:-}" in
    /*) data="$XDG_DATA_HOME" ;;
    *) data="$HOME/.local/share" ;;
  esac
  case "$(uname -s)/$(uname -m)" in
    Darwin/arm64) kind=macos-arm64 ;;
    # A shell under Rosetta says x86_64 on Apple silicon too.
    Darwin/x86_64) if [ "$(sysctl -n hw.optional.arm64 2>/dev/null || true)" = 1 ]; then kind=macos-arm64; else kind=macos-x64; fi ;;
    Linux/x86_64) kind=linux-x64 ;;
    Linux/aarch64) kind=linux-arm64 ;;
    *) fail "there is no build for $(uname -s) on $(uname -m) yet." ;;
  esac

  if [ "$remove" = 1 ]; then
    rm -f "$bin/patch-gui" "$bin/patch-tui" "$data/applications/patch-gui.desktop" "$data/icons/hicolor/scalable/apps/patch-gui.svg"
    case "$kind" in
      macos-*) rm -rf "$HOME/Applications/Patch.app" ;;
      linux-*) refresh_desktop ;;
    esac
    say "Patch is removed."
    return
  fi

  case "$kind" in
    macos-*)
      major="$(sw_vers -productVersion | cut -d. -f1)"
      [ "$major" -ge 15 ] || fail "it needs macOS 15 or newer."
      ;;
    linux-*)
      # musl's ldd has no such line, and its systems can't run the build.
      glibc="$( (ldd --version 2>/dev/null || true) | sed -n '1s/.* \([0-9]*\.[0-9]*\)$/\1/p')"
      [ -n "$glibc" ] || fail "it needs a Linux with glibc 2.39 or newer, such as Ubuntu 24.04 or Fedora 40."
      [ "$(printf '2.39\n%s\n' "$glibc" | sort -V | head -n 1)" = 2.39 ] || fail "it needs glibc 2.39 or newer, such as in Ubuntu 24.04 or Fedora 40. This is $glibc."
      ;;
  esac

  tmp="$(mktemp -d)"
  icon_tmp=""
  desktop_tmp=""
  trap 'rm -rf "$tmp" ${icon_tmp:+"$icon_tmp"} ${desktop_tmp:+"$desktop_tmp"}' EXIT INT TERM
  file="patch-$kind.tar.gz"
  curl -fsSL "$site/release/desktop/$channel.json" -o "$tmp/manifest.json" || fail "can't reach $site."
  parsed="$(LC_ALL=C awk -v target="$kind" '
    BEGIN { s = "" }
    { s = (NR == 1 ? $0 : s "\n" $0) }
    END {
      n = length(s)
      p = 1
      depth = 0
      err = 0
      version = ""
      url = ""
      size = ""
      sha256 = ""
      while (p <= n) {
        c = substr(s, p, 1)
        if (c == " " || c == "\t" || c == "\r" || c == "\n") { p++; continue }
        if (c == "{") {
          depth++
          kind[depth] = "{"
          key[depth] = ""
          want_key[depth] = 1
          p++
        } else if (c == "}") {
          if (depth <= 0 || kind[depth] != "{") { err = 1; break }
          depth--
          p++
        } else if (c == "[") {
          depth++
          kind[depth] = "["
          key[depth] = ""
          want_key[depth] = 0
          p++
        } else if (c == "]") {
          if (depth <= 0 || kind[depth] != "[") { err = 1; break }
          depth--
          p++
        } else if (c == ":") {
          if (depth <= 0 || kind[depth] != "{") { err = 1; break }
          want_key[depth] = 0
          p++
        } else if (c == ",") {
          if (depth <= 0) { err = 1; break }
          if (kind[depth] == "{") { want_key[depth] = 1; key[depth] = "" }
          p++
        } else if (c == "\"") {
          p++
          val = ""
          closed = 0
          while (p <= n) {
            ch = substr(s, p, 1)
            if (ch == "\"") { p++; closed = 1; break }
            if (ch == "\\") {
              p++
              if (p > n) { err = 1; break }
              esc = substr(s, p, 1)
              if (esc == "\"" || esc == "\\" || esc == "/") val = val esc
              else if (esc == "b") val = val "\b"
              else if (esc == "f") val = val "\f"
              else if (esc == "n") val = val "\n"
              else if (esc == "r") val = val "\r"
              else if (esc == "t") val = val "\t"
              else { err = 1; break }
              p++
            } else {
              val = val ch
              p++
            }
          }
          if (!closed || err) { err = 1; break }
          if (depth > 0 && kind[depth] == "{" && want_key[depth] == 1) {
            key[depth] = val
          } else if (depth == 1 && key[1] == "version") {
            version = val
          } else if (depth == 3 && key[1] == "targets" && key[2] == target) {
            if (key[3] == "url") url = val
            else if (key[3] == "sha256") sha256 = val
          }
        } else {
          start = p
          while (p <= n) {
            ch = substr(s, p, 1)
            if (ch == " " || ch == "\t" || ch == "\r" || ch == "\n" || ch == "," || ch == "}" || ch == "]") break
            p++
          }
          tok = substr(s, start, p - start)
          if (tok == "") { err = 1; break }
          if (depth == 3 && key[1] == "targets" && key[2] == target && key[3] == "size") {
            if (tok ~ /^[0-9]+$/) size = tok
          }
        }
      }
      if (err || depth != 0 || version == "" || url == "" || size == "" || sha256 == "") exit 1
      if (index(version, "\n") || index(url, "\n") || index(size, "\n") || index(sha256, "\n")) exit 1
      printf "%s\n%s\n%s\n%s\n", version, size, sha256, url
    }
  ' "$tmp/manifest.json")" || fail "no $kind build in the $channel release."
  {
    IFS= read -r version
    IFS= read -r size
    IFS= read -r sha256
    IFS= read -r url
  } <<EOF
$parsed
EOF
  case "$url" in
    "$site/release/"*) ;;
    *) fail "invalid download URL in manifest." ;;
  esac
  if [ -n "$expected_version" ] && [ "$version" != "$expected_version" ]; then
    fail "manifest version changed ($version, expected $expected_version)."
  fi
  case "$size" in
    ""|*[!0123456789]*) fail "invalid manifest size." ;;
  esac
  want="$(printf '%s' "$sha256" | tr A-Z a-z)"
  case "$want" in
    *[!0123456789abcdef]*) fail "invalid manifest checksum." ;;
  esac
  [ "${#want}" -eq 64 ] || fail "invalid manifest checksum."

  say "Getting Patch $version..."
  curl -fsSL "$url" -o "$tmp/$file" || fail "the download didn't finish. Try again."
  actual_size="$(wc -c < "$tmp/$file" | tr -d '[:space:]')"
  [ "$actual_size" = "$size" ] || fail "the download is damaged. Try again."
  if command -v sha256sum >/dev/null 2>&1; then have="$(sha256sum "$tmp/$file")"; else have="$(shasum -a 256 "$tmp/$file")"; fi
  have="$(printf '%s' "${have%% *}" | tr A-Z a-z)"
  [ "$want" = "$have" ] || fail "the download is damaged. Try again."
  mkdir "$tmp/new"
  tar -xzf "$tmp/$file" -C "$tmp/new"
  case "$kind" in
    macos-*) "$tmp/new/Patch.app/Contents/MacOS/patch-gui" --version >/dev/null || fail "this build doesn't run here." ;;
    linux-*) "$tmp/new/patch-gui" --version >/dev/null || fail "this build doesn't run here." ;;
  esac

  # The program is put beside the old one, then takes its place in one step: a copy that is open
  # keeps running.
  mkdir -p "$bin"
  rm -f "$bin/patch-tui"
  put() { cp "$1" "$bin/.$2.new" && chmod 755 "$bin/.$2.new" && mv -f "$bin/.$2.new" "$bin/$2"; }
  case "$kind" in
    macos-*)
      apps="$HOME/Applications"
      mkdir -p "$apps"
      rm -rf "$apps/.Patch.new" "$apps/.Patch.old"
      cp -R "$tmp/new/Patch.app" "$apps/.Patch.new"
      if [ -d "$apps/Patch.app" ]; then mv "$apps/Patch.app" "$apps/.Patch.old"; fi
      mv "$apps/.Patch.new" "$apps/Patch.app"
      rm -rf "$apps/.Patch.old"
      ln -sf "$apps/Patch.app/Contents/MacOS/patch-gui" "$bin/patch-gui"
      ;;
    linux-*)
      put "$tmp/new/patch-gui" patch-gui
      apps_dir="$data/applications"
      icon_dir="$data/icons/hicolor/scalable/apps"
      icon_file="$icon_dir/patch-gui.svg"
      desktop_file="$apps_dir/patch-gui.desktop"
      mkdir -p "$apps_dir" "$icon_dir"
      [ ! -d "$icon_file" ] || fail "$icon_file is a directory."
      [ ! -d "$desktop_file" ] || fail "$desktop_file is a directory."
      icon_tmp="$(mktemp "$icon_dir/.patch-gui.svg.XXXXXX")"
      cp "$tmp/new/patch.svg" "$icon_tmp"
      chmod 644 "$icon_tmp"
      mv -f "$icon_tmp" "$icon_file"
      icon_tmp=""
      exec_bin="$(desktop_exec_esc "$bin/patch-gui")"
      case "$bin/patch-gui" in
        *%*|*=*) exec_line="/usr/bin/env \"$exec_bin\"" ;;
        *) exec_line="\"$exec_bin\"" ;;
      esac
      icon_path="$(desktop_icon_esc "$icon_file")"
      desktop_tmp="$(mktemp "$apps_dir/.patch-gui.desktop.XXXXXX")"
      cat > "$desktop_tmp" <<DESKTOP
[Desktop Entry]
Type=Application
Name=Patch
Comment=A GitHub client
Exec=$exec_line
Icon=$icon_path
StartupWMClass=patch-gui
Categories=Development;
DESKTOP
      chmod 644 "$desktop_tmp"
      mv -f "$desktop_tmp" "$desktop_file"
      desktop_tmp=""
      refresh_desktop
      ;;
  esac

  if [ "$quiet" = 1 ]; then return; fi
  say "Patch $version is installed."
  case "$kind" in macos-*) say "  Patch.app is in ~/Applications" ;; *) say "  Patch is in your app menu" ;; esac
  say "  patch-gui opens the window"
  case ":${PATH:-}:" in
    *":$bin:"*) ;;
    *)
      shell_name="${SHELL:-}"
      case "${shell_name##*/}" in zsh) rc="$HOME/.zshrc" ;; bash) rc="$HOME/.bashrc" ;; *) rc="$HOME/.profile" ;; esac
      line='export PATH="$HOME/.local/bin:$PATH"'
      grep -qsF "$line" "$rc" || printf '\n%s\n' "$line" >> "$rc"
      say "  It is on your PATH in new terminals ($rc)"
      ;;
  esac
  if ! command -v gh >/dev/null 2>&1; then
    say ""
    say "Patch signs in through the GitHub CLI. Get it from https://cli.github.com, then run: gh auth login"
  elif ! gh auth status >/dev/null 2>&1; then
    say ""
    say "Sign the GitHub CLI in, and Patch is too: gh auth login"
  fi
}

main "$@"
