---
description: Make a desktop app for macOS and Linux with azu new --native, work on it in its window, and build its installer.
---

# A desktop app

## Overview & visual demo

An azu app can run in a window of its own instead of a browser. The window and the app talk over a private socket: an
installed app opens no network port. The person who installs it needs no Crystal, Rust or Node.

<figure><img src="../assets/native/window.png" alt="The list of posts of a generated app in a desktop window with its menu"><figcaption><p>A scaffold's list in the window of an installed app, on Linux.</p></figcaption></figure>

```mermaid
flowchart LR
  A["azu new notes --native"] --> B["azu dev --native"]
  B --> C["azu native:build"]
  C --> D[".deb, .app, .dmg"]
  D --> E["Installed: window, private socket, server, SQLite file"]
```

### What you need

- Crystal, and Node.js 22 or later
- [Rust](https://rustup.rs): the window is a small Rust program from azu itself, built with [Tauri](https://tauri.app)
- on Linux, WebKitGTK 4.1's development files: `apt install libwebkit2gtk-4.1-dev` on Debian and Ubuntu
- macOS or Linux. Windows is not supported.

## Quickstart

```bash
azu new notes --native
cd notes
npm install
azu db:setup
azu dev --native
```

The first run builds the window, which takes some minutes. After that, a change of a page shows at once, and a change of
the Crystal code opens the window again. `azu dev` without `--native` still serves the app to a browser.

`azu new --native` makes a web project with `inertia-react` (choose another with `--frontend`), SQLite and no JoobQ. Everything
else is as in any web project, generators included:

```bash
azu generate scaffold Post title:string body:text --inertia
azu db:migrate
```

`azu doctor` says what is missing on your computer.

## Realistic output

```text
$ azu native:build
[02:10:04] [INFO ] Assets...
[02:10:05] [INFO ] Server...
[02:14:31] [INFO ] Files...
[02:14:31] [INFO ] Bundle...
src-tauri/target/release/bundle/deb/Notes_0.1.0_amd64.deb (32.0MiB)
```

### An existing project

```bash
azu generate native
```

This adds the window to a web project and prints what it could not wire in by itself. The window works in development with
any database. To be installed, the app has to keep its data in SQLite, and jobs do not run there, since a person's
computer has no Redis.

## What is in the project

| File | Holds |
| --- | --- |
| `src-tauri/tauri.conf.json` | The app's name, identifier, icons and window size |
| `src-tauri/icons/` | The icons. Make yours with `npx tauri icon my-icon.png` |
| `src/initializers/native.cr` | The menu; also the place for a tray icon, shortcuts and notifications |
| `src/db/native_migrations.cr` | Brings an installed app's database up to date |

Commit `src-tauri/Cargo.lock` once it is there: it pins the versions the window is built with.

{% hint style="warning" %}
Choose your own `identifier` in `src-tauri/tauri.conf.json` before anyone installs the app. The person's data is kept
under it, so changing it later starts them with an empty app.
{% endhint %}

What the app can do with the computer (dialogs, notifications, the keychain, terminals, updates) is in
`lib/azu/docs/reference/api/native.md`.

## Build the installer

```bash
azu native:build
```

This makes a `.deb` on Linux, and an `.app` and a `.dmg` on macOS. See [azu native:build](../command-reference/azu-native-build.md).

## What happens on a person's computer

- The database, the app's secrets and its log are in the person's data folder: `~/.local/share/<identifier>` on Linux,
  `~/Library/Application Support/<identifier>` on macOS.
- After an update, the app applies the new migrations before it opens. It first copies the database to `copies/`, and
  keeps the last three copies.
- If a migration fails, the window says so and names the copy.
- If the database is from a newer version of the app, the window says so and changes nothing.

{% hint style="info" %}
To see why an installed app does not work, read `logs/app.log` in that folder.
{% endhint %}

## Do's and don'ts

- Do write the app's files below `Azu::Native.data_dir`. An installed app may not write beside its program.
- Don't edit a migration once it was in a released version: people have applied it.
- Do raise the version in `shard.yml` for every release.
- Don't enqueue jobs in an app that people install.
