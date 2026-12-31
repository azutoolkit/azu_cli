---
description: Add uploaded files to an application (azu/storage), see how many it keeps, and delete the ones no record has.
---

# azu storage:*

## Overview

`azu storage:install` gives a web or api project files that belong to records. `azu storage:status` counts them, and
`azu storage:purge` deletes the ones no record has. The last two compile and load `src/<project>.cr` (the server is not
started) and use the database the app uses.

<figure><img src="../assets/terminal-ui/19-dev-commands.png" alt="The Commands panel of azu dev, listing the commands it can run"><figcaption><p>The Commands panel of <code>azu dev</code>, which lists <code>storage:status</code> and <code>storage:purge</code> in an app that loads azu/storage (the screenshot was taken before they were added).</p></figcaption></figure>

```mermaid
flowchart LR
  Install[azu storage:install] --> Migrate[azu db:migrate]
  Migrate --> Scaffold["azu g scaffold post cover:attachment"]
  Scaffold --> Files[Files in storage/, S3 or Google Cloud Storage]
  Files --> Status[azu storage:status]
  Status --> Purge[azu storage:purge]
```

{% hint style="info" %}
`storage:install` needs an azu with `azu/storage/cql`; `storage:status`, `storage:purge` and the Storage view of
`azu dev` need azu 1.33.0 or later. With an older one the commands say so and end with exit code 1.
{% endhint %}

## Quickstart

```sh
azu storage:install
azu storage:install --with variants
azu generate scaffold Post title:string cover:attachment photos:attachments
azu db:migrate
azu storage:status
azu storage:purge --dry-run
```

`storage:install` writes the migration of the three `azu_storage_*` tables and `src/initializers/storage.cr`, which serves
the files below `/files`. It adds the settings to `.env.example`, a random `STORAGE_SECRET` to the git-ignored `.env`,
`storage/` to `.gitignore` and `.dockerignore`, and a volume to the project's `Dockerfile`. `--force` replaces the
initializer when it exists.

| Setting | Meaning | Default |
|---|---|---|
| `STORAGE_URL` | `disk:PATH`, `s3://bucket?region=eu-west-1` or `gcs://bucket`; S3 and Google need their `require` in the initializer | the directory `storage/`; production does not boot without it |
| `STORAGE_SECRET` | Signs the addresses of files | required in production |

`--with variants,previews,analysis` also loads azu's modules for resized images, images of PDFs and videos, and sizes and
durations, now or later in a project that has the initializer. They run programs: the runtime stage of the `Dockerfile`
gets their packages, and [azu doctor](azu-doctor.md) names those missing on this machine. An azu without the module is refused.

| Module | Packages |
|---|---|
| `variants` | `libvips-tools` (or ImageMagick) |
| `previews`, `analysis` | `libvips-tools`, `poppler-utils`, `ffmpeg` |

| Option of `storage:purge` | Meaning | Default |
|---|---|---|
| `--older-than HOURS` | Only files kept longer than this | `48` |
| `--dry-run` | Count the files, delete nothing | off |
| `--yes` | Delete without asking; needed without a terminal | off |

`storage:status` and `storage:purge` answer one document with `--json`. `failed` of a purge counts files whose service
refused to delete them; the command then ends with exit code 1.

## Realistic output

```text
$ azu storage:status
disk  Disk  (new files go here)
5 files, 2.02KiB; 3 not attached to a record
$ azu storage:purge --dry-run
Would delete 1 file, 2.0KiB
```

## Do's and don'ts

{% hint style="success" %}
Do run `Azu::Storage::SweepJob` on a schedule in an app with jobs. It deletes the same files as `storage:purge`.
{% endhint %}

{% hint style="danger" %}
Don't run `storage:purge` in an app that keeps files on purpose without attaching them to a record: it deletes those too.
{% endhint %}

## See also

- [Scaffold](../generators/scaffold.md#uploaded-files), for what the generated form and API do with files
- [azu doctor](azu-doctor.md), which checks `STORAGE_URL` and `STORAGE_SECRET`
