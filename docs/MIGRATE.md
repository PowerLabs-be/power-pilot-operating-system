# From Home Assistant OS to Power Pilot OS

Your device keeps its integrations, automations, history, users and apps. Power Pilot OS is installed next to Home Assistant OS, in the second system slot that every device has for updates. After the restart it takes over the same data.

It takes about 15 minutes. Your home keeps running until the restart; the restart itself takes a few minutes.

## You need

- Home Assistant **OS** 18.3 or newer, on the stable update channel. You see it in Settings, System, Repairs, menu, "System information". "Container" installations have no OS and can't be migrated.
- One of these devices: Raspberry Pi 4 or 5 (64 bit), Home Assistant Green or Yellow, a PC (generic x86-64), or a virtual machine.
- An internet connection and 5 GB of free space.
- Access to the system itself, step 2.

If one of these does not fit, use [backup and restore](#the-other-way-backup-and-restore).

## 1. Make a backup and take it off the device

1. Settings, System, Backups, "Backup now", manual backup. Include everything: settings, history, media and all apps.
2. Download it to your computer.
3. Save the encryption key too: Backups, settings, "Download emergency kit". Without it the backup can't be opened.

On a virtual machine: make a snapshot as well.

## 2. Open a command line on the system

An SSH *app* is not enough, that is only a part of the system.

- **With a screen and keyboard, or the console of the virtual machine**: you see `ha >`. Type `login`. The prompt becomes `#`.
- **Without**: put a file `authorized_keys` with your public SSH key on a USB stick with the name `CONFIG`, put it in the device and restart it. Then `ssh -p 22222 root@homeassistant.local`. When you are done with everything on this page, remove the stick and close this door: `rm /root/.ssh/authorized_keys`, then restart.

## 3. Check, then install

The first two lines look up which version Power Pilot offers now. A newer one on the releases page is still being tried.

```sh
cd /mnt/data
version=$(curl -fsSL https://raw.githubusercontent.com/PowerLabs-be/power-pilot-version/master/stable.json | jq -r '.hassos[]' | head -n 1)
curl -fLO "https://github.com/PowerLabs-be/power-pilot-operating-system/releases/download/${version}/pp-migrate.sh"
sh pp-migrate.sh --check
```

`--check` changes nothing. Every line that says `STOP` tells what to do first. When it says "This device is ready":

```sh
sh pp-migrate.sh
```

It asks about your backup, downloads everything while your home keeps running, checks the signature, and installs. Then restart:

```sh
ha host reboot
```

Use this command. Don't pull the plug and don't use the power button: a Raspberry Pi 5 tries the new system only after a normal restart. If it starts Home Assistant OS again, run `sh pp-migrate.sh` once more.

## 4. After the restart

Open the same address as before and log in as before. In Settings, System, Repairs, menu, System information you now see Power Pilot OS. The version of Core is the same; updates come from Power Pilot from now on.

Do you still see the name Home Assistant? Then the device had no internet during the start. Your home works, it only uses the old Core. Restart once more when the connection is back: `ha host reboot`.

Remove the script: `rm /mnt/data/pp-migrate.sh`.

Something wrong? [Go back to Home Assistant OS](WAY-BACK.md), your data stays.

## The other way: backup and restore

For a new device, a device that is not in the list, or when you like to start clean:

1. Update Home Assistant to the Core version that Power Pilot offers. This matters: a backup of a newer Core does not work on an older one.
2. Make and download a backup as in step 1.
3. Write the Power Pilot OS image to the device and start it.
4. On the welcome page choose to restore from a backup, and give the encryption key.

Network settings, host name and SSH keys are not in a backup.
