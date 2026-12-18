# redback-pvoutput

[![CI](https://github.com/sethkor/redback-pvoutput/actions/workflows/ci.yml/badge.svg)](https://github.com/sethkor/redback-pvoutput/actions/workflows/ci.yml)
[![OpenSSF Scorecard](https://api.scorecard.dev/projects/github.com/sethkor/redback-pvoutput/badge)](https://scorecard.dev/viewer/?uri=github.com/sethkor/redback-pvoutput)
[![Release](https://img.shields.io/github/v/release/sethkor/redback-pvoutput)](https://github.com/sethkor/redback-pvoutput/releases/latest)
[![License: GPL-3.0](https://img.shields.io/github/license/sethkor/redback-pvoutput)](LICENSE)

Fetches data from [Redback Technologies](https://redbacktech.com/) for your inverter and pushes to [PVOutput](https://pvoutput.org/)

## Requirements

- `bash`, `curl`, `jq` and `base64`
- GNU `date`; on macOS that's `gdate`, from Homebrew's `coreutils` (`brew install coreutils jq`)

## Setup

Download `redback-pvoutput.sh` and `redback-pvoutput.env.example` from the [latest release](https://github.com/sethkor/redback-pvoutput/releases/latest)
(check it against the release's `SHA256SUMS` with `sha256sum -c SHA256SUMS --ignore-missing`, or
`shasum -a 256 -c` on macOS) and make it executable (`chmod +x redback-pvoutput.sh`), or clone the repo.

Each release's script also carries a signed build provenance attestation. Check that it was built by the release
workflow from `main`, not by a workflow on some other branch (from v0.1.1, which also attaches the Sigstore bundle,
`redback-pvoutput.sh.sigstore.json`, so the check works offline; leave out `--bundle …` to look it up on GitHub):

```
gh attestation verify redback-pvoutput.sh --bundle redback-pvoutput.sh.sigstore.json \
  -R sethkor/redback-pvoutput \
  --signer-workflow sethkor/redback-pvoutput/.github/workflows/release.yml --source-ref refs/heads/main
```

You'll need the following variables set. Since cron doesn't read your shell's startup files, keep them in a file
only you can read: copy [redback-pvoutput.env.example](redback-pvoutput.env.example) to `~/.redback-pvoutput.env`,
`chmod 600` it and fill it in:

```
# Redback API Credentials
export RB_CLIENT_ID=<your_redback_client_key>
export RB_CLIENT_SECRET=<your_redback_client_secret>

# PVOutput API credentials
export PVOUTPUT_API_KEY=<your_pvoutput_api_key>
export PVOUTPUT_SYSTEM_ID=<your_pvoutput_system_id>

# Only if your Redback account has more than one site: the one this PVOutput system is for
# export RB_SITE_ID=<your_redback_site_id>
```

You can request the redback info from redback by raising a support request asking for api access.

You can generate your PVOutput API key yourself on your PVOutput settings page.
Your system id is the system you create in PVOutput to identify your solar setup, the id is unique.

With more than one Redback site, the script stops and lists them rather than send them all to one PVOutput system:
give each site its own PVOutput system and its own cron line, with `RB_SITE_ID` and `PVOUTPUT_SYSTEM_ID` set to match.

## Running it

Try it once by hand first. `--dry-run` reads Redback and prints what it would upload without sending anything to
PVOutput, so only the two Redback variables are needed for it:

```
. ~/.redback-pvoutput.env && ./redback-pvoutput.sh --dry-run
```

It only needs to run once every 5 minutes, so cron suits it (`crontab -e`):

```
*/5 * * * * . "$HOME/.redback-pvoutput.env" && /path/to/redback-pvoutput.sh
```

PVOutput takes the system's local date and time, and the script converts Redback's UTC time with the machine's
time zone. If the machine isn't in the same time zone as your solar system, add the system's to the env file,
e.g. `export TZ=Australia/Perth` (the example file has the line).

Errors go to stderr with exit status 1, so cron mails them to you, or add `>>"$HOME/redback-pvoutput.log" 2>&1` to
the line to keep a log. Nothing is printed when it works, or when there's nothing to upload.

On macOS cron's `PATH` won't find Homebrew's tools; [crontab.sh](crontab.sh) is the wrapper I use there: it sets
`PATH`, reads `~/.redback-pvoutput.env` and runs the script (`*/5 * * * * /path/to/crontab.sh`).

## What it uploads
Every reading Redback's data has, from its `EnergyData/<site>/Dynamic` answer:

| PVOutput | What | From |
|---|---|---|
| `v2` | Generation power (W) | `PvPowerInstantaneouskW` |
| `v1` | Generation energy (lifetime Wh, `c1`) | `PvAllTimeEnergykWh` |
| `v3` | Consumption energy (lifetime Wh, `c1`) | `LoadAllTimeEnergykWh` |
| `v4` | Consumption power (W) | generation + grid import - grid export + battery discharge, over all phases |
| `v5` | Temperature (C) | `InverterTemperatureC`: the inverter's, not the weather's |
| `v6` | Voltage (V) | the average of the phases' `VoltageInstantaneousV` |

`c1` tells PVOutput which energy values are lifetime totals (1: both, 2: generation, 3: consumption), so it works
out each day's energy from them. Generation power is required; a reading that's missing or isn't a number is
left out. With consumption readings it uploads at night too, with `v2=0`.

## Tested with
A Redback ST10000 inverter. If you run it with other Redback hardware, an issue saying whether it worked helps
others.

## AI assistance
AI tools have helped write this repo, the script and its tests included. Every change is reviewed and tested
before it's merged.

## Do you take feature requests?
Yes I do: [open an issue](https://github.com/sethkor/redback-pvoutput/issues/new/choose). Fixes are welcome too, see
[CONTRIBUTING.md](CONTRIBUTING.md). Found a security problem? See [SECURITY.md](SECURITY.md).

## Does this work with Home Assistant?
No not yet. You can find a good HASS HACS integration here, but it doesn't send to PVOutput: https://github.com/juicejuice/homeassistant_redback

## Sponsoring
If it's useful to you, you can [sponsor me on GitHub](https://github.com/sponsors/sethkor). Thank you. Sponsoring buys no priority or support.
