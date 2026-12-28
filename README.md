# Power Pilot OS

The operating system of Power Pilot: [Home Assistant OS](https://github.com/home-assistant/operating-system) with another name, our own update source and our own update certificate. An existing Home Assistant OS can become Power Pilot OS and keep everything on it.

This is not a fork. It holds only our additions; a build takes the upstream version named in `upstream.env` and puts them on top.

- [Move from Home Assistant OS to Power Pilot OS](docs/MIGRATE.md)
- [Go back to Home Assistant OS](docs/WAY-BACK.md)
- [The update certificate](pki/README.md)

Power Pilot is based on the open source project Home Assistant. It is not affiliated with or endorsed by the Open Home Foundation or Nabu Casa.

## Follow a new Home Assistant OS

```sh
scripts/bump-upstream.sh 19.0        # writes the tag and its commit
tests/run.sh                         # about a minute, needs Docker
```

Commit, open a pull request, and wait for it to turn green: the build then ran for real, and a virtual machine moved from Home Assistant OS to the result and back. If upstream changed something we depend on, a step fails and names it.

## Release

1. The Core and Supervisor images named in [the version file](https://github.com/PowerLabs-be/power-pilot-version) exist. The build takes the Supervisor and the first-boot page from there.
2. In GitHub: Actions, Build, Run workflow on `power-pilot`, tick "release". Or push a tag that is equal to the version.
3. Every board is built and the migration is tested. Then GitHub asks you to approve the last job, which signs and publishes.
4. Put the new OS version in the version file. Only then do devices see it.

Version numbers are upstream's. To build the same upstream version again, set `RESPIN=1` in `upstream.env`: 19.0 becomes 19.0.1.

## What is where

| | |
|---|---|
| `upstream.env` | the Home Assistant OS version, tag and commit |
| `boards.json` | the boards we build. Remove a line to drop one |
| `power-pilot/meta.append` | name, certificate |
| `power-pilot/power-pilot.config` | Buildroot settings: version file, texts, overlay |
| `power-pilot/rootfs-overlay/` | files added to the system, with the service `power-pilot-adopt` |
| `power-pilot/scripts/` | last changes to the system, and checks that stop a wrong build |
| `power-pilot/pki/keyring.pem` | our root certificate, the only one a device trusts. Made once, see [pki/README.md](pki/README.md) |
| `migrate/pp-migrate.sh` | the migration, published with each release |
| `scripts/` | the steps of the build, also usable by hand |
| `tests/` | quick tests, and the migration in a virtual machine |

### Kept as upstream has it, on purpose

- `ID=haos` and the file names `haos_*.raucb`. The Supervisor and the update check of the device ask for exactly these.
- The Supervisor. `SUPERVISOR_VERSION_URL` makes it read our version file. That file names the official image, or the one of `power-pilot-supervisor` when we need a fix in it. Devices follow a change in both directions, without a new OS.
- The hostname `homeassistant`, so existing links keep working.

### What `power-pilot-adopt` does

It runs before the Supervisor on every start and looks at what is on the device. It makes sure that the newest Supervisor there is the one that starts, whether it has the official name or ours. On the data of a Home Assistant OS it replaces a Supervisor of 2026.12.4 or older (those ignore our version file), and puts the names of our images in `updater.json`. The Supervisor then switches Core to our image, at the same version. A Core image that the user chose by hand is not touched. On every later start it finds nothing to do and does not use the network.

If it can't get a newer Supervisor, the device starts with the old one, still as Home Assistant, and the next start tries again. The failed service is shown under Repairs.

## Build on your own computer

Linux on x86 with Docker, about 40 GB of disk and some hours.

```sh
scripts/prepare-upstream.sh os
scripts/prepare-signing.sh signing                 # throwaway key
export PP_SIGNING=signing
scripts/builder.sh os make ova_defconfig
scripts/builder.sh os /pp/scripts/configure.sh
scripts/builder.sh os make                         # os/output/images/
```
