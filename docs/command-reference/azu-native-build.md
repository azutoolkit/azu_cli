---
description: Build the installer of a desktop app with azu native:build, sign it, and choose which files it makes.
---

# azu native:build

## Overview & visual demo

Makes the files a person installs, for the system the command runs on. It needs a project with a desktop window
([azu new --native](azu-new.md), or `azu generate native`), its packages (`npm install`) and Rust. `azu doctor` checks them.

<figure><img src="../assets/native/window.png" alt="The list of posts of a generated app in a desktop window with its menu"><figcaption><p>What the installer puts on a person's computer.</p></figcaption></figure>

```mermaid
flowchart LR
  A["npm run build"] --> D["Tauri bundler"]
  B["Server, libraries included"] --> D
  C["public/"] --> D
  D --> E[".deb / .app and .dmg"]
```

## Quickstart & options

```bash
azu native:build
azu native:build --bundles deb,appimage
azu native:build --fast --json
```

| Option | Description | Default |
| --- | --- | --- |
| `--bundles LIST` | `deb`, `appimage`, `rpm` on Linux; `app`, `dmg` on macOS | `deb`; `app,dmg` |
| `--fast` | Leave the server unoptimized: a quick build to try the installer with | off |

With `--json` stdout is one document: `{v, files: [{path, bytes}], seconds}`.

## Realistic output

```text
$ azu native:build --bundles deb,appimage
[02:10:04] [INFO ] Assets...
[02:10:05] [INFO ] Server...
[02:14:31] [INFO ] Files...
[02:14:31] [INFO ] Bundle...
src-tauri/target/release/bundle/appimage/Notes_0.1.0_amd64.AppImage (98.4MiB)
src-tauri/target/release/bundle/deb/Notes_0.1.0_amd64.deb (32.0MiB)
```

Exit codes: `0` done; `1` a step failed, or something the build needs is missing; `2` invalid usage, such as `--bundles dmg` on
Linux.

## What it does

1. Builds the pages' assets (`npm run build`).
2. Builds the server from the first target in `shard.yml`. Its libraries are included in the program. The command stops
   and names the ones it could not include; installing their static versions solves that.
3. Copies `public/` into the bundle. `.env` files are never copied.
4. Builds the window and the installer. The version is the one in `shard.yml`.

{% hint style="info" %}
A program built on a new Linux does not start on an older one. Build on the oldest release you support.
{% endhint %}

## Updates on Linux

The app can replace itself only as an AppImage, so build it with `--bundles appimage`. The bundler downloads the tools for it.
A `.deb` is updated by installing the next one.

## Signing

Signing is Tauri's, which reads its own environment variables: `APPLE_SIGNING_IDENTITY` and the `APPLE_*` variables for macOS,
`TAURI_SIGNING_PRIVATE_KEY` for updates. This command passes them on, and never asks for a key, stores one or prints one. See
Tauri's guides for [macOS](https://tauri.app/distribute/sign/macos/) and [updates](https://tauri.app/plugin/updater/).

{% hint style="warning" %}
An unsigned macOS app opens on the computer that built it. macOS stops it on others.
{% endhint %}

## Do's and don'ts

- Do set `version` in `shard.yml` and your own `identifier` in `src-tauri/tauri.conf.json` before a release.
- Don't put a key in the project or in `.env`: give it to the one command, or keep it in your CI's secrets.
- Do build once per system: a `.deb` needs Linux, a `.dmg` needs macOS.
- Don't release what `--fast` made.
