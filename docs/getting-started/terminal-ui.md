---
description: Navigate Azu's development dashboard, inspect live data, and keep your terminal under control.
---

# Terminal UI

## Overview & visual demo

`azu dev` combines Azu's browser dashboard metrics with local development tools. Overview uses five aligned metric cards per row when space allows, followed by side-by-side latest logs and SQL queries. Tab focuses either feed, `j/k` or PgUp/PgDn scrolls it, and Enter opens its full inspector. Narrow terminals reduce columns; shorter terminals give the feeds a separate `[` / `]` page. Its header identifies the application, section, process state, PID, and port. The sidebar groups observation, data, jobs, and development features.

<figure><img src="../assets/terminal-ui/mission-control/overview-theme-preview.png" alt="Azu Overview with a fixed sidebar and a paged metric grid"><figcaption><p>Real renderer, sample data. The grid adapts to your terminal.</p></figcaption></figure>

```mermaid
flowchart LR
  App[Running application] --> Snapshot[Private telemetry socket]
  Snapshot --> Overview[Overview cards]
  Overview --> Detail[Scrollable inspectors]
  Palette[Ctrl-P palette] --> Detail
```

## Quickstart & command syntax

```bash
azu dev
azu dev --ui plain
```

Rich mode uses the terminal's alternate screen and restores it on exit. Plain mode is useful for pipes, logs, and restricted terminals.

| Key | Action |
| --- | --- |
| Ctrl-P | Search views and commands in sidebar order |
| Alt-Left / Alt-Right | Previous / next sidebar section |
| `?` or `h`, Esc | Open or close contextual help |
| `b` | Collapse or expand the sidebar |
| `[` / `]` | Change Overview pages, Database or JoobQ subviews |
| Tab / Shift-Tab | Change card or inspector focus |
| arrows, `j` / `k` | Select a card or list item |
| Enter | Inspect the selection |
| `/`, Esc | Filter, then clear the filter |
| PageUp / PageDown | Scroll the focused list or details |
| `g`, `:` | Open Generators / compose a command |
| Backtick | Open the local console |
| `q` | Quit; disconnect in production monitoring |

Direct navigation follows the sidebar and stays stable when features are disabled:

| Key | Screen | Key | Screen |
| --- | --- | --- | --- |
| `1` | Overview | `6` | Sessions |
| `2` | Errors | `7` | Database |
| `3` | Tracing | `8` | Cache |
| `4` | Logs | `9` | JoobQ |
| `5` | Profiler | `0` | Queues & Activity |
| `c` | Components | `m` | Mailers |
| `F` | Features | `p` | Pipeline |
| `o` | Storage | `I` | Mailbox |

Use `[` / `]` for Overview pages, Database subviews, or embedded JoobQ views. Standalone `azu joobq` also retains `1` / `2` / `3` for its own views. The console opens with the backtick key; Build (`d`), Commands (`x`) and Configuration (`v`) also remain in Ctrl-P. `?` opens help rather than Commands. These replace the previous scattered numeric and uppercase shortcuts.

Text-entry views keep letters as input. Ctrl-P remains available from the console. At widths below 104 columns, use the palette instead of the sidebar. Overview pages keep the header and footer fixed; long details scroll inside their viewport.

### Find the right screen

| Group | Views and purpose |
| --- | --- |
| Observe | Overview health/cards; Errors and exception details; Tracing: each request and job as a waterfall, distributions, endpoints; highlighted Logs; Profiler spans and GC trend |
| Data & Access | Sessions lifecycle and backend; Database summary, SQL/pool, schema, migrations; Cache operations |
| Jobs | JoobQ workers/workflows/DLQ; Queues & Activity counters |
| Develop | Commands, Console, Build, Config, Generators, Serve, Routes, Pipeline, Doctor, Components, Mailers, Features, Storage, Mailbox |

Develop contains the local tools in this order: Commands (`x`), Console (backtick), Build (`d`), Config (`v`), Generators (`g`), Serve (`S`), Routes (`a`), Pipeline (`p`), Doctor (`D`), then Components (`c`), Mailers (`m`), Features (`F`), Storage (`o`) and Mailbox (`I`). Pipeline draws the app's middleware chain as a flowchart, request down and response back up; the arrow keys, PgUp/PgDn and Home/End scroll a long chain, and `M` shows it as Mermaid source to copy. They are also searchable through Ctrl-P. Enter in Generators opens the reviewed command editor. Serve shows and restarts the existing development server; it does not spawn a second server. Enter in Routes or Doctor refreshes their command output through the existing runner. Local execution tools are hidden in production monitoring. SQL is a Database subview; the `s` shortcut opens its inspector.

## Realistic output

```text
System health
100 · All systems nominal
Health of recorded traffic

Uptime          Memory (RSS)     Latency           Active routes
4m 44s          28.7 MB          0.15 ms p50       15
Since ...       GC heap 5.8 MB   16.7 ms p99       9 GET / 3 POST / ...

Page 1/2 · [ / ] page · Tab select · Enter inspect
```

*Illustrative values. The health score describes recorded traffic, not a deployment readiness certification.*

## Do's and don'ts

{% hint style="info" %}
**Read the state.** Disabled features are hidden. Enabled features with no samples show an empty state. Missing adapters show unavailable. A stale feed keeps its last sample marked stale.
{% endhint %}

{% hint style="warning" %}
**Counts have scope.** Cookie sessions cannot report an active-session inventory. Redis connectivity does not prove workers are running. Overview graphs use filled bars with a zero baseline, scaled to the visible peak. When samples must be grouped, each bar retains the highest value in its group. Memory graphs show GC heap samples; the RSS number is separate. ASCII terminals use `#` and `+` bars.
{% endhint %}

{% hint style="success" %}
**Inspect safely.** JoobQ replay requires confirmation. Sessions and Mailers are inspection views: they do not revoke sessions or send messages. Production connections retain their read-only restrictions.
{% endhint %}
