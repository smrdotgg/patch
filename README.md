<img src="assets/icon.svg" width="64" height="64" alt="">

# Patch

A desktop GitHub client, written in [Blood](https://blood-lang.org) with nothing but its own
packages. It shows code, issues, pull requests with their diffs, Actions runs, and your notifications.

Install it from [patch.smr.gg](https://patch.smr.gg). It signs in through the [GitHub CLI](https://cli.github.com), so
run `gh auth login` once.

```sh
patch-gui                      # open Patch
patch-gui cli/cli              # …at a repository
patch-gui cli/cli#9000         # …at an issue or a pull request
patch-gui https://github.com/… # …at any page it knows
```

## Layout

| Folder | What is in it |
| --- | --- |
| `core/` | GitHub client (`gh`), what GitHub answers, pages and addresses, Markdown, diffs, logs, updates |
| `gui/` | The desktop app, on Blood's `ui` |
| `website/` | [patch.smr.gg](https://patch.smr.gg), with the installers |

`core/github.blood` is the only place that talks to GitHub. It has one way to sign in, the GitHub CLI; another would be
one more layer for its `GitHub` service.

## Building

```sh
scripts/setup.sh                                   # Blood 0.0.28, and on Linux what its ui package links with
blood test
(cd gui && blood build --dev -o /tmp/patch-gui) && /tmp/patch-gui cli/cli
scripts/build.sh 0.1.0 out                         # release builds, packed for the installers
```

`patch-gui … --shot page.png --headless-daemon` saves a picture of a page without opening a window.

The desktop app follows the system's theme until another is chosen from the top bar. `--auto`, `--light` and `--dark`
pick one for a single launch.

Everything in the window can be drawn larger or smaller, from 75% to 160%, while the window keeps its size. The account's
menu has the buttons under Zoom, Patch remembers the choice, and `--zoom 125` picks one for a single launch. The keys,
unless others are chosen:

| | macOS | Windows and Linux |
| --- | --- | --- |
| Zoom in | `⌘ +` or `⌃ +` (also without Shift, as `=`) | `Ctrl +` (also without Shift, as `=`) |
| Zoom out | `⌘ -` or `⌃ -` | `Ctrl -` |
| Back to 100% | `⌘ 0` or `⌃ 0` | `Ctrl 0` |

The network debugger, on the top bar and in the account's menu, disables every cache and slows requests down to 3G, Slow 4G
or Fast 4G, as Chrome's DevTools do. Patch always starts with the cache on and no throttling.

The window has tabs. Each has its own page, history, scrolling and drafts, and all of them share one account, one cache and
one queue to GitHub: what loads or changes in a tab is there in the others, and nothing is asked for twice. `⌘` or `Ctrl`
with a click opens a link in a tab in the background, and with `⇧` as well in front. The middle button still opens it in the
browser, and closes a tab when it is pressed on one. These keys are always the same:

| | macOS | Windows and Linux |
| --- | --- | --- |
| New tab | `⌘ T` | `Ctrl T` |
| Close the tab | `⌘ W` | `Ctrl W` |
| Close the window with all its tabs | `⌘ ⇧ W` | |
| Next tab | `⌃ Tab` or `⌘ ⇧ ]` | `Ctrl Tab` or `Ctrl Shift ]` |
| Previous tab | `⌃ ⇧ Tab` or `⌘ ⇧ [` | `Ctrl Shift Tab` or `Ctrl Shift [` |
| The first to the eighth tab | `⌘ 1` to `⌘ 8` | `Ctrl 1` to `Ctrl 8` |
| The last tab | `⌘ 9` | `Ctrl 9` |

`patch-gui cli/cli --home cli/cli#1` opens three tabs and shows the last one, or with `--tab 1` the first.

Patch opens ready to type. On the start page every key press filters your repositories, `↓` and `↑` choose one, and `Enter`
opens it. With none chosen, `Enter` searches GitHub, or opens what is typed as `owner/name`. The list comes from the disk
cache at once, and is refreshed in the background.

`⌘ /` on macOS, and `Ctrl /` on Windows and Linux, lists the keyboard shortcuts, as does Keyboard shortcuts in the account's
menu. Click the keys of an action and press others, or turn them off. These are the ones to start with, with Ctrl for ⌘ on
Windows and Linux:

| | |
| --- | --- |
| Go Home | `⌘ ⇧ H` |
| Back, Forward | `⌘ [` or `⌥ ←`, `⌘ ]` or `⌥ →` |
| Refresh | `⌘ R` |
| Code, Issues, Pull requests, Actions, Projects, Settings of a repository | `⌥ 1` to `⌥ 6`, or `Alt 1` to `Alt 6` |
| Zoom in, Zoom out, Reset zoom | as above |
| Submit issue or comment | `⌘ ↩` |
| Keyboard shortcuts | `⌘ /` |

While ⌥ or Alt is held, the tabs of a repository show their shortcuts above them, and with other keys those that go with what
is held. `⌘ 1` to `⌘ 9` are for the window's own tabs. Where an older version saved one of those for a repository's tab, that
has its keys from above again.

Patch remembers them in `patch/shortcuts` in the config folder, a line for each, like `go_home=cmd+shift+h`, `back=alt+b` or
`refresh=none`. Until that file is there, Go Home has the keys in `patch/home_shortcut`, where older versions kept them.

When the GitHub CLI has more than one account, or `GH_TOKEN` or `GITHUB_TOKEN` is set, the account's menu lists them under
Account. The choice is Patch's own: it never runs `gh auth switch` or writes to `gh`'s files, so terminals keep the account
they use. Patch remembers the name in `patch/account` in the config folder, and reads the token from `gh` each time it starts.
If that fails, Patch goes back to the account `gh` uses and the menu says why.

The account tagged `default` is the one `gh` uses. Choosing it follows `gh` again, also when `gh auth switch` changes it. With
`GH_TOKEN` or `GITHUB_TOKEN` set, no account is tagged, and an Environment row stands for that token instead. Patch looks for
changes to `gh`'s accounts when you come back to the window and when you open the menu, without asking GitHub.

Pages can load before you open them. The account's menu has the choice under Prefetch, and Patch remembers it:

| Prefetch | What loads ahead of time |
| --- | --- |
| No prefetch | Nothing |
| On hover / focus | A link the pointer or the keyboard rests on |
| On screen-view | Every link that is on screen, once scrolling stops. This is the default |
| On render | Every link on the page, up to 20 pages a visit |

Prefetches wait until the open page has loaded, run up to six at a time, and stop for a minute when GitHub's request limit is
used up. The last two choices make at most 30 requests a visit.

Whatever the choice, when you create or change an issue or a pull request, Patch loads the lists it is in again behind the page
you are on, so that they have it when you go back.

## Releases and updates

[apps.yml](.github/workflows/apps.yml) checks, tests, and builds every pushed branch for macOS, Windows and Linux,
tries the installers on each, publishes the builds to [release.smr.gg](https://release.smr.gg), and updates the
website (external fork pull requests that touch the app run checks and tests only).

- `main` builds `0.1.<run number>`, publishes on `stable` (`https://patch.smr.gg/release/desktop/stable.json`), and
  creates a GitHub release (`v0.1.<run number>`).
- `preview` builds `0.1.0-preview.<run number>`, publishes on `beta`, and creates a GitHub prerelease.
- Every other branch builds `0.0.0-preview.<run number>` and publishes on `preview-<slug>` (which expires
  automatically after 30 days), without creating a GitHub release.

Installed copies poll `https://patch.smr.gg/release/desktop/<channel>.json` with `ETag` (`If-None-Match`) when they
start and every six hours, respect `rollout_percent` and `required` flags, and install any differing version
(including rollbacks). The new version opens the next time, or at once via the account menu's restart action. When a
preview channel expires (`404`), installed preview copies automatically fall back to `stable`.

## Commit hook

The `.githooks/commit-msg` hook rejects commit messages that credit Claude or Anthropic.
Enable it in an existing clone with:

```sh
scripts/install-hooks.sh
```

CI checks every commit message with the same hook.

## Website

[website/](website/) is deployed by [website.yml](.github/workflows/website.yml) with SST on Cloudflare Workers:

| Branch | Address |
| --- | --- |
| `main` | [patch.smr.gg](https://patch.smr.gg) |
| any other | `<alias>-patch.smr.gg`, removed when its PR is merged or the branch is deleted |

`website/scripts/branch.mjs` maps a branch to its alias, SST stage and release channel. Cloudflare routes
`https://patch.smr.gg/release/*` to `release.smr.gg` while `https://patch.smr.gg/` serves the static site. The
workflow reads `CLOUDFLARE_DEFAULT_ACCOUNT_ID` and `CLOUDFLARE_API_TOKEN` from GitHub repository secrets.

## Credits

Created in [T3 Code](https://t3.codes). [Third-party notices](THIRD-PARTY-NOTICES.md).
