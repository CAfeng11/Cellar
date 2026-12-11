# Cellar — macOS Homebrew GUI + Node/Python Runtime Doctor

[简体中文](README.zh-CN.md)

[![Platform](https://img.shields.io/badge/macOS-14%2B-black)](https://support.apple.com/macos)
![Swift](https://img.shields.io/badge/Swift-5-orange)
[![Release](https://img.shields.io/github/v/release/CAfeng11/Cellar?label=release)](https://github.com/CAfeng11/Cellar/releases/latest)
[![CI](https://github.com/CAfeng11/Cellar/actions/workflows/ci.yml/badge.svg)](https://github.com/CAfeng11/Cellar/actions/workflows/ci.yml)
![License](https://img.shields.io/badge/license-MIT-green)

**Fix Homebrew update confusion and Node/Python PATH conflicts from a native macOS app.**

Cellar is a native SwiftUI menu bar app and full-window workspace for explainable
Homebrew maintenance and local runtime diagnostics. It shows what needs attention,
why terminal and GUI environments disagree, and what a proposed repair will change
before anything is modified.

<p align="center">
  <a href="docs/images/cellar-demo.gif">
    <img src="docs/images/cellar-demo.gif" alt="Cellar dashboard, package library, and Runtime Doctor demo" width="900">
  </a>
</p>

<p align="center"><em>Dashboard → package library → Runtime Doctor in 10 seconds.</em></p>

## Download

[**Download Cellar 2.2.3 build 2 Unsigned Preview (Universal App)**](https://github.com/CAfeng11/Cellar/releases/latest/download/Cellar-macOS-unsigned.zip)

[**Cellar 2.2.8 build 8 Unnotarized Preview (Universal App)**](https://github.com/CAfeng11/Cellar/releases/tag/v2.2.8-beta.1)

Requirements: macOS 14 or newer and an existing Homebrew installation. The release
is a Universal app for Apple Silicon and Intel Macs.

> This stable-channel preview is not Developer ID signed or notarized. macOS will identify it as coming
> from an unidentified developer. After moving Cellar to Applications, Control-click
> the app and choose **Open**, then confirm **Open**. Only download it from this
> repository and verify the SHA-256 file on the release page.

A signed and notarized stable build is planned. This unsigned preview is provided now
so people can evaluate Cellar without installing Xcode.

## What's new in 2.2.3 build 2

The September 20, 2026 revision replaces the earlier build under the same `v2.2.3`
tag. If you downloaded the previous package, download it again and verify it using
the updated SHA-256 file on the [release page](https://github.com/CAfeng11/Cellar/releases/tag/v2.2.3).

- Xcode license errors now show the cause, impact, and next steps directly in the
  interface, with a copyable command. Cellar does not accept the license or run
  administrator commands automatically.
- Runtime status distinguishes unchecked, scanning, failed, and successful scans.
  A previous snapshot is not presented as proof that the current environment is healthy.
- Failed Homebrew checks no longer appear as “not checked” or a green empty list.
  Each failure has one detailed diagnosis card; raw errors remain expandable.

Validation: 87 local tests passed, GitHub CI passed on macOS 14 and macOS 26, and
installed-app update checks, library refresh, and runtime scans were verified.
See [CHANGELOG.md](CHANGELOG.md) for the full history.

## Why Cellar

Homebrew, version managers, GUI apps, and login shells can each work correctly on
their own while producing a confusing combined state:

- Is there actually something worth updating today?
- Why do the app bundle, Homebrew receipt, and repository report different versions?
- Why can Terminal find Node or Python while a GUI app cannot?
- Which PATH is authoritative, and what would a repair affect?

Cellar does not replace Homebrew or a runtime manager. It turns their existing state
into an observable, explainable, and reversible maintenance workflow.

## What makes it different

| | Cellar | Typical Homebrew GUI |
|---|---|---|
| Homebrew package maintenance | Yes | Yes |
| App bundle vs receipt vs repository version | Explained separately | Often shown as one update state |
| GUI PATH vs login-shell PATH | Compared directly | Usually out of scope |
| Node/Python version-manager diagnostics | Runtime Doctor | Usually out of scope |
| Repairs | Scope, command, verification, and rollback shown | Varies |
| Risky environment changes | Never silent | Varies |

Cellar is for developers and Mac power users who want a GUI without losing the
evidence behind the result.

## Core features

### Homebrew maintenance

- Menu bar count for ordinary outdated packages
- Fast `brew outdated` snapshots with a separate `brew update` threshold
- Individual and batch upgrades, Formula pin/unpin, install, uninstall, and cleanup
- Separate states for ordinary updates, self-updating Casks, repository-version
  differences, and Homebrew receipt differences
- App bundle version inspection instead of treating a receipt as the installed app
- Structured proxy, DNS, network, endpoint, permission, timeout, missing-brew, and Xcode-license
  diagnostics
- Cancellation and post-operation verification summaries for long-running work

### Runtime Doctor

- Node and Python observed in the same workspace
- GUI and login-shell PATH, interpreter, and package-manager comparison
- Homebrew, nvm, fnm, Volta, pyenv, conda, pipx, and uv source detection
- Global-tool versions, latest-version freshness, source, and check time
- Minimal Trusted PATH, Observe Only, full shell mirroring, and expert policy modes
- High-risk actions default to an explained command, impact scope, and rollback plan

### Explainable state

- A dashboard that answers “does this need action?” and “what comes next?”
- A package library that does not mislabel every version difference as an upgrade
- Structured events for important outcomes and raw logs for advanced investigation
- Exportable reports containing diagnostics, PATH policy, reliability findings, and
  repair history

## Safety and privacy

- Cellar does not silently rewrite shell configuration.
- Complete environment variables, proxy credentials, and registry credentials are
  not persisted.
- Runtime global tools are not mixed into the ordinary Homebrew upgrade queue.
- Installed size is not presented as download size.
- GUI PATH writes show their scope and rollback command first.

See [Architecture](docs/ARCHITECTURE.md) for module boundaries and [Security](SECURITY.md)
for the threat model and vulnerability-reporting process.

## Current source version

The source tree is **Cellar 2.2.10 build 10**. The published preview and stable
downloads are 2.2.8 build 8 and 2.2.3 build 2, respectively.

For supported, checksum-pinned Homebrew packages, Cellar preserves partial
downloads between attempts and verifies each complete archive before handing it
to Homebrew. The download idle timer counts only time while macOS is awake.
When a Cask operation requires administrator authorization, Cellar shows a secure
password prompt and pauses the idle timer while the prompt is open.

During Homebrew checks and metadata refreshes, Cellar verifies and quarantines a
damaged Portable Ruby cache archive before retrying the command. Whitespace-only
package name filters are treated as empty.

Earlier fixes preserve cancelled download outcomes, associate progress
with files opened by the current Homebrew process and its children, compare
Formula versions using the linked keg, and retain early errors alongside the
useful end of a failed command's output. Overall failure and verified partial
completion remain separate.

Validation of the preceding 2.2.5 download fixes: 127 tests passed with no failures
or skips, and the Universal macOS
Release build passed. Installed-app GUI interaction and screenshots verified
linked versions and retained kegs for three Formulae. The unchanged diagnostic
view was also checked in an isolated native window using an actual failed
upgrade log; this was a GUI replay rather than a new installed-app failure.

Runtime Doctor discovers versioned Homebrew Python and `opt/.../libexec/bin` aliases.
Minimal Trusted PATH keeps the login Shell-selected Python ahead of generic aliases
while retaining Node and user tools. Alignment checks both runtimes and reports
remaining warnings explicitly; it does not silently select a new Shell interpreter
or edit shell configuration. The preceding 2.2.6 suite contained 136 passing tests.

Formula repository versions include Homebrew revision metadata. Matching linked
versions no longer show a false revision difference; retained kegs and actual
outdated candidates remain separate. The 2.2.7 suite contained 144 passing tests.

## Build from source

Source builds require macOS 14+, Xcode 26+, and Homebrew.

```bash
git clone https://github.com/CAfeng11/Cellar.git
cd Cellar
./script/build_and_run.sh
```

Useful modes:

```bash
./script/build_and_run.sh --verify
./script/build_and_run.sh --logs
./script/build_and_run.sh --debug
```

You can also open `Cellar.xcodeproj` and run the shared `Cellar` scheme.

## Test

```bash
./script/test.sh
```

CI runs the same test entry point. Release packaging and notarization are documented
in [Releasing Cellar](docs/RELEASING.md).

## Contributing

Focused, verifiable contributions are welcome, especially around Homebrew behavior,
SwiftUI accessibility, menu bar UX, runtime-manager detection, tests, and docs.

Read [CONTRIBUTING.md](CONTRIBUTING.md) and [CODE_OF_CONDUCT.md](CODE_OF_CONDUCT.md)
before opening a pull request. Use the issue templates for bugs and feature requests.

Cellar is currently maintained by one person. See [ROADMAP.md](ROADMAP.md) for the
current direction and [CHANGELOG.md](CHANGELOG.md) for visible changes.

## License

[MIT License](LICENSE)
