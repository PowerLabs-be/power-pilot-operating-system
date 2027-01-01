# Back to Home Assistant OS

Your data stays in place in all these ways. You need the command line of the system for each of them, see [step 2 of the migration](MIGRATE.md#2-open-a-command-line-on-the-system).

**You need a working internet connection, before you start.** Home Assistant OS first deletes the Power Pilot Core and then downloads its own. With internet that takes a few minutes and you get the same version, with [one exception](#a-core-version-with-four-numbers). Without internet nothing in your home works until the connection is back. It then goes on by itself, but may install its newest Core instead of the same version. The same happens when the device falls back to the old system by itself. Your data is not touched by this.

Never go back to an *older Core*. The database and the settings of a newer Core can't be read by an older one. The ways below don't do that.

### A Core version with four numbers

Look in Settings, System, Repairs, menu, System information. A version such as 2026.12.4.1 is a repair by Power Pilot, and Home Assistant does not have it. Your data stays, but make a [full backup](MIGRATE.md#1-make-a-backup-and-take-it-off-the-device) first. Going back then takes two starts, and your home does not work during the download of each. On a Raspberry Pi 4 with an SD card that is about 10 minutes each time.

1. The first start downloads the Power Pilot Core again. After that your home works, on Home Assistant OS.
2. The next start installs the newest Core of Home Assistant, which can be a much newer one. Don't leave that to a power cut: choose a good moment yourself and use `ha host reboot`. During the download the web page looks like that of a new device. Wait and don't do anything, your home comes back by itself.

## Soon after the migration

Home Assistant OS is still in the other slot, until the first update of Power Pilot OS.

```sh
ha os info                    # boot_slots: one of them has your old version
ha os boot-slot other
```

The device restarts by itself. The first start takes some minutes longer because of the downloads. The same command brings you to Power Pilot OS again. But if Core was updated in the meantime, first wait until Power Pilot has that version too: [`sh pp-migrate.sh --check`](MIGRATE.md#3-check-then-install) tells you.

## Later

After an update both slots hold Power Pilot OS. Then install Home Assistant OS as an update. Power Pilot only trusts updates of Power Labs, so tell it for once to trust those of Home Assistant:

```sh
. /etc/os-release
V=19.0                        # a Home Assistant OS version, not older than the one you have
mkdir -p /mnt/data/back && cd /mnt/data/back
curl -fLO "https://github.com/home-assistant/operating-system/releases/download/$V/haos_$VARIANT_ID-$V.raucb"
curl -fL -o ca.pem "https://raw.githubusercontent.com/home-assistant/operating-system/$V/buildroot-external/ota/rel-ca.pem"

cp -R /etc/rauc /run/back-rauc
cat ca.pem >> /run/back-rauc/keyring.pem
mount -o bind /run/back-rauc /etc/rauc
rauc install "$PWD/haos_$VARIANT_ID-$V.raucb"
umount /etc/rauc
cd / && rm -r /mnt/data/back
ha host reboot
```

`rauc install` must end with "succeeded". Restart with the command, not with the power button.

## When the device does not start any more

- **It does not start at all.** The start program tries the new system three times and then takes the old one. It does not always restart by itself, so turn the power off and on, up to three times, and give it five minutes each time. A Raspberry Pi 5 needs one time.
- **It starts, but the web page does not come.** Give it ten minutes, then use `ha os boot-slot other`. A keyboard and screen show what is wrong.
- **Nothing helps.** Write the official image to the device and restore your backup. The one from before the migration always works, a newer one of Power Pilot [mostly](#a-backup-of-power-pilot-on-home-assistant).

## A backup of Power Pilot on Home Assistant

This is also the way to another device. Make and download the backup [as you did for the migration](MIGRATE.md#1-make-a-backup-and-take-it-off-the-device). Start the new Home Assistant OS, choose "Upload backup" on its welcome page and tick everything, also "Apps". Users, history, automations and apps come back, with the Core of Home Assistant.

**"Backup was made on supervisor version ..., can't restore on ... Must update supervisor first."** Power Pilot can have a newer Supervisor than Home Assistant. Nothing was changed. Wait until Home Assistant has that version too: it installs it by itself. Can't you wait? Then change the number in the file. Do this on a Mac or Linux computer, with the version that Home Assistant names after "can't restore on" in place of 2026.12.4:

```sh
perl -pe 's/("supervisor_version": *")([^"]*)"/$1 . "2026.12.4\"" . " " x (length($2) - 9)/e' backup.tar > backup-ha.tar
```

9 is the number of characters in `2026.12.4`. Upload the new file. Don't unpack the backup and pack it again: a locked one then no longer accepts its key.

What still reminds you of Power Pilot:

- Voice assistants keep the name that they have, such as "Power Pilot 1".
- Repairs can show a notice with a technical name, such as `power_pilot: backup_moved_to_device`. Open it and press "Submit", then it is gone.
- Were you logged in to Home Assistant Cloud before the migration? Home Assistant finds that login again. Choose its speech engine again in your voice assistants, and its location in the settings of your backups.

## What the migration left behind

`/mnt/data/supervisor/updater.json.haos` is a copy of the file with Home Assistant's versions, from before the migration. Nothing reads it. You can delete it.
