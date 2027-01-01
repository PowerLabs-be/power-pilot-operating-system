# Power Pilot OS

The operating system of Power Pilot: [Home Assistant OS](https://github.com/home-assistant/operating-system) with another name, our own update source and our own update certificate. An existing Home Assistant OS can become Power Pilot OS and keep everything on it.

This is not a fork. It holds only our additions; a build takes the upstream version named in `upstream.env` and puts them on top. Something to change or repair? See [Our own fixes](#our-own-fixes).

- [Move from Home Assistant OS to Power Pilot OS](docs/MIGRATE.md)
- [Go back to Home Assistant OS](docs/WAY-BACK.md)
- [The update certificate](pki/README.md)

Power Pilot is based on the open source project Home Assistant. It is not affiliated with or endorsed by the Open Home Foundation or Nabu Casa.

## Follow a new Home Assistant OS

The workflow Upstream looks every Monday, tries the new version and opens an issue with the result. It also names release candidates, with `rc` in the number. You can skip those and wait for the final version.

1. Did the [daily update](https://github.com/PowerLabs-be/power-pilot-version#the-daily-update) prepare a newer Supervisor? Merge that first, because the build takes the Supervisor from there.
2. On your computer, with 19.1 as the example:

   ```sh
   git switch power-pilot && git pull
   git switch -c os-19.1
   scripts/bump-upstream.sh 19.1        # says if our fixes fit, writes the tag and its commit
   tests/run.sh                         # about a minute, needs Docker
   git commit -am "Build on Home Assistant OS 19.1"
   git push -u origin os-19.1
   ```

3. Open the pull request with this address: `https://github.com/PowerLabs-be/power-pilot-operating-system/compare/power-pilot...os-19.1?expand=1`. The button on GitHub, and `gh pr create`, can choose the repository of Home Assistant instead of ours.
4. Wait for it to turn green, about 1.5 hours: the build then ran for real, and a virtual machine moved from Home Assistant OS to the result and back. If upstream changed something we depend on, a step fails and names it.
5. Merge, then [release](#release).

## Release

Once, before the first release, on GitHub:

- Settings, General, Default branch: choose `power-pilot`. Otherwise "Run workflow" refuses a release, and GitHub never starts the weekly tests.
- Make [the update certificate](pki/README.md) and give it to the environment `release`.

Then every time:

1. The Core and Supervisor images named in [the version file](https://github.com/PowerLabs-be/power-pilot-version) exist. The build takes the Supervisor and the first-boot page from there.
2. In GitHub: Actions, Build, Run workflow on `power-pilot`, tick "release". Or push a tag that is equal to the version.
3. Every board is built and the migration is tested. That takes 3 to 5 hours. Then open the run, click "Review deployments", tick `release` and approve. The last job signs and publishes, in a few minutes.
4. Put the new OS version in the version file, [its README says how](https://github.com/PowerLabs-be/power-pilot-version#release-a-version). Only then do devices see it.

After installing, a device asks for a restart under Repairs. The new version runs after that.

Is a version bad? Withdraw it in the version file, its README says how. `pp-migrate.sh` then refuses it too.

Version numbers are upstream's. To build the same upstream version again, for example with a new fix, set `RESPIN=1` in `upstream.env`, the next time 2, and so on. 19.0 becomes 19.0.1. A release candidate gets two more digits: 19.0.rc1 becomes 19.0.rc101. A published version never changes: without a new number the release stops at the start and says so.

## Our own fixes

| To change | Put it in |
|---|---|
| The interface | [power-pilot-frontend](https://github.com/PowerLabs-be/power-pilot-frontend) |
| Core or an integration | [power-pilot-core](https://github.com/PowerLabs-be/power-pilot-core) |
| The Supervisor | [power-pilot-supervisor](https://github.com/PowerLabs-be/power-pilot-supervisor) |
| The kernel: a driver or option that is off | `power-pilot/kernel.config` |
| The kernel: its code | a patch in `power-pilot/patches/linux/` |
| A program in the system: its code | a patch in `power-pilot/patches/<package>/`, with the name from [Buildroot](https://github.com/home-assistant/buildroot/tree/2024.02.x-haos/package) |
| An extra program | `BR2_PACKAGE_<NAME>=y` in `power-pilot/power-pilot.config` |
| An extra file | `power-pilot/rootfs-overlay/`, firmware in `usr/lib/firmware/` |
| Home Assistant OS itself: its scripts, services and settings per board | a fix in `fixes/`, made with `./fixes.sh` |

Useful for everybody? Then also offer it to Home Assistant, or to the makers of that program. Once they have it, we can drop ours.

**A fix with `./fixes.sh`.** One commit is one fix. Say in the message why we need it.

```sh
./fixes.sh open                      # the source of Home Assistant OS, in work/
# change something in work/ and commit it there
./fixes.sh save                      # writes it to fixes/
./fixes.sh backport <commit>         # instead: take a change that Home Assistant made but did not release
                                     # yet, for example a newer kernel. Then save
```

**A patch for the kernel or a program.** Many already exist: add `.patch` to the address of a commit on GitHub and save that file. It has to fit exactly on the version we use.

**Only for some boards.** The Raspberry Pi and Yellow boards have the kernel of Raspberry Pi, the others the standard one, so not every patch or option suits all of them. Make a second folder or file and name it in `power-pilot.config`, with the boards in front:

```
[rpi4-64 rpi5-64 yellow] BR2_GLOBAL_PATCH_DIR+="$(BR2_EXTERNAL_POWERPILOT_PATH)/patches-raspberrypi"
[rpi4-64 rpi5-64 yellow] BR2_LINUX_KERNEL_CONFIG_FRAGMENT_FILES+="$(BR2_EXTERNAL_POWERPILOT_PATH)/kernel-raspberrypi.config"
```

**Try it.** This takes some minutes and puts every patch on the real source, for every board:

```sh
scripts/prepare-upstream.sh os
PP_SIGNING=$(mktemp -d) scripts/builder.sh os /pp/tests/test_config.sh
```

It does not check the names of kernel options, only a real build does.

A pull request does the same and builds the board `ova`. For a kernel option, or a patch for another board, also build that one: Actions, Build, Run workflow, choose your branch and fill in the board.

**Release it.** Raise `RESPIN` as above, then [release](#release).

**With a new Home Assistant OS.** `scripts/bump-upstream.sh` says for each fix in `fixes/`:

| | |
|---|---|
| `fits` | nothing to do: the files it changes are exactly what they were when you saved it |
| `moved` | normal at an update, those files changed: `./fixes.sh update <version>`, then `./fixes.sh save` |
| `in upstream` | Home Assistant has it now. The same two commands drop ours |
| `conflict` | the same two, but git first asks you to solve something in `work/` |

It changes nothing until all of them fit. A patch in `power-pilot/patches/` that no longer fits stops the pull request: take a newer one, or delete it when the new version has the change.

## What is where

| | |
|---|---|
| `upstream.env` | the Home Assistant OS version, tag and commit |
| `boards.json` | the boards we build. Remove a line to drop one |
| `power-pilot/meta.append` | name, certificate |
| `power-pilot/power-pilot.config` | Buildroot settings: version file, texts, overlay, extra programs |
| `power-pilot/kernel.config`, `power-pilot/patches/` | our options and patches for the kernel and programs |
| `fixes/`, `fixes.sh` | our changes to the source of Home Assistant OS |
| `power-pilot/rootfs-overlay/` | files added to the system, with the services `power-pilot-adopt` and `power-pilot-retry` |
| `power-pilot/scripts/` | last changes to the system, and checks that stop a wrong build |
| `power-pilot/pki/keyring.pem` | our root certificate, the only one a device trusts. Made once, see [pki/README.md](pki/README.md) |
| `migrate/pp-migrate.sh` | the migration, published with each release |
| `scripts/` | the steps of the build, also usable by hand |
| `tests/` | quick tests, and the migration in a virtual machine |

### Kept as upstream has it, on purpose

- `ID=haos` and the file names `haos_*.raucb`. The Supervisor and the update check of the device ask for exactly these.
- The Supervisor. `SUPERVISOR_VERSION_URL` makes it read our version file. That file names the official image, or the one of `power-pilot-supervisor` when we need a fix in it. Devices follow a change in both directions, without a new OS.
- The hostname `homeassistant` on a device that came from Home Assistant OS, so existing links keep working. Only a new installation is `powerpilot`, and its address `http://powerpilot.local`.

### What `power-pilot-adopt` does

It runs before the Supervisor on every start and looks at what is on the device. It makes sure that the newest Supervisor there is the one that starts, whether it has the official name or ours. On the data of a Home Assistant OS it replaces a Supervisor of 2026.12.4 or older (those ignore our version file), and puts the names of our images in `updater.json`. The Supervisor then switches Core to our image, at the same version. A Core image that the user chose by hand is not touched. On every later start it finds nothing to do and does not use the network.

If it can't get a newer Supervisor, the device starts with the old one, still as Home Assistant, and the next start tries again. The failed service is shown under Repairs.

### When the Supervisor does not start

Home Assistant OS tries five times, about a minute in all, and then waits for somebody to restart the device. Ours tries again every six hours, with the service `power-pilot-retry`. So when we take back a bad Supervisor and delete its image, devices repair themselves. Core keeps running in the meantime.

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
