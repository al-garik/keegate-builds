# keegate-builds — release channel for keegate (Keenetic/Netcraze + Entware)

Paired binaries for [keegate](https://github.com/al-garik/keegate) (xray management
stack for Keenetic routers): every release contains, for each CPU family, an
`xray` core built at the release tag **and** the `keegate`/`keegated` binaries
compiled against that exact xray-core pin (paired-release invariant), plus
`meta.json` + `SHA256SUMS` (sha256 of every asset).

## Install (one command, from the router shell)

```sh
ssh root@192.168.1.1
sh -c 'curl -fsSL --http1.1 https://raw.githubusercontent.com/al-garik/keegate-builds/main/install.sh | sh'
```

The installer detects the CPU (aarch64 → arm64, mips → mipsle softfloat,
armv7l → arm7 experimental), downloads the latest release, verifies sha256
against `SHA256SUMS`, installs to `/opt` (xray → `/opt/sbin`), places
`S05keegate` + config templates (never overwriting existing config), imports
an existing `/opt/etc/xray/configs` into `desired.json` when none exists, and
ensures the 5-min guardian cron line. Flags: `--version vX.Y.Z`, `--dry-run`,
`--url <mirror-base>` (mirror layout: `<base>/latest` + `<base>/<tag>/<asset>`).

Coming from xkeen? After installing, read the cutover section in the keegate
repo docs (`docs/BUILD-DEPLOY.md`) — the stack installs alongside and takes
over in one maintenance-window script.

## Update (in the router UI, once keegate runs)

The keegated daemon checks this channel once a day and shows an update card in
the web UI: **Stage** (download + sha + exec-verify into `.partial`) → **Swap**
(atomic rename with `.prev` snapshot) → the existing **Restart core** button.
Nothing restarts on its own; the running core stays live until you press it.
CLI equivalent: `keegate update check|stage <tag>|swap <tag>|rollback`.

## Releases

Tags mirror xray-core releases (e.g. `v26.11.9`). Assets per tag:

| asset | content |
|---|---|
| `xray-linux-arm64` | core for aarch64 Entware (Peak, Titan, Ultra 2, Giga 2…) |
| `xray-linux-mipsle` | core for mipsel softfloat Entware (Hero, Ultra, Viva, Giant…) |
| `xray-linux-arm7` | armv7 softfloat — **experimental, untested** |
| `keegate-linux-*`, `keegated-linux-*` | paired CLI + daemon built at the same core pin |
| `meta.json` | tag, core commit, date, go version, arch map with sha256 |
| `SHA256SUMS` | sha256 of every asset above |

A tag is published only when the paired-build CI job passes `go test ./internal/...`
of keegate against that core commit (golden round-trip = the config-semantics oracle).

## Trust

Downloads are HTTPS from GitHub; integrity is sha256-pinned in `meta.json`.
If GitHub is unreachable/rotten from your location, mirror the releases dir
statically (any HTTP server with the layout above) and pass `--url`.
