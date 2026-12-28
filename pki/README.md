# The update certificate

Every Power Pilot device installs only updates that are signed by us. This page explains how to make what is needed for that. You do it once, on your own computer, in about ten minutes. After that you repeat step 3 every 18 months.

## What it is

| | What it does | Where it lives | Valid |
|---|---|---|---|
| **Root key** (`root.key`) | Makes signing certificates. Nothing else. | On two USB sticks, in two places. Never on GitHub, never in mail or cloud storage. | 20 years |
| **Root certificate** (`root.pem`) | Built into every device: "trust what this root has approved". Public. | In this repository, as `power-pilot/pki/keyring.pem`. | 20 years |
| **Signing key and certificate** (`release-<date>.key` and `.pem`) | Sign the updates. | In GitHub, as secrets of the environment `release`. | 4 years |

Why two levels: if the key on GitHub leaks, you make a new one with the root and carry on. If the *root key* is lost or leaks, no device in the field can be updated any more without visiting it. So guard the root key and its passphrase like the key of your safe.

## 1. Make the root (once)

Open a terminal in this repository. The keys go in a directory outside it; the script refuses to put them inside.

```sh
pki/create-pki.sh root ~/power-pilot-pki
```

It asks for a new passphrase, twice, and then once more to use it. Make it long and save it in your password manager **before** you type it.

At the end it shows a fingerprint, a line of 64 characters. Publish it on your website too, so people can compare it.

## 2. Put the root certificate in the repository (once)

```sh
cp ~/power-pilot-pki/root.pem power-pilot/pki/keyring.pem
git add power-pilot/pki/keyring.pem
```

Commit it. This file is public. After the first device is sold it must never change without a plan, because devices only trust the root they were built with.

## 3. Make a signing certificate (now, and every 18 months)

```sh
pki/create-pki.sh release ~/power-pilot-pki
```

It asks for the passphrase of the root and makes a certificate with today's date in its name. It also signs something with it and checks the result, and it prints the two commands for step 4.

## 4. Give it to GitHub

On GitHub, once: Settings, Environments, New environment, name `release`.

- *Required reviewers*: yourself. GitHub then asks you before it signs anything.
- *Deployment branches and tags*: "Selected", add the branch `power-pilot` and the tag pattern `[0-9]*`.

Then run the two `gh secret set` commands that step 3 printed. The old secrets `RAUC_CERTIFICATE` and `RAUC_PRIVATE_KEY` of the *repository* (Settings, Secrets and variables, Actions, "Repository secrets") must be deleted: every workflow can read those.

## 5. Store the root away

1. Copy `root.key` and `root.pem` to two USB sticks and store them in two buildings.
2. Try one: `openssl pkey -in /Volumes/STICK/root.key -noout` must ask for the passphrase and then print nothing.
3. Delete the directory `~/power-pilot-pki`, and empty the trash. Check that no backup or cloud service copied it.

For the next signing certificate, copy both root files back to `~/power-pilot-pki`, do steps 3 and 4, and delete them again.

## A new root, when the old one is lost

Devices trust only the old root, so the new one has to arrive in an update with the old signature. That works as long as the signing certificate on GitHub is valid, and devices need time to install it. So don't wait.

1. Make a new root in another directory: `pki/create-pki.sh root ~/power-pilot-pki-new`. Put its fingerprint on your website.
2. Put it in the system, and keep the old one next to it to sign with:

   ```sh
   git mv power-pilot/pki/keyring.pem power-pilot/pki/signing-root.pem
   cp ~/power-pilot-pki-new/root.pem power-pilot/pki/keyring.pem
   git add power-pilot/pki
   ```

3. Leave the secrets on GitHub as they are and release an OS version. A device that installs it trusts only the new root from then on.
4. In `power-pilot-version`, name this version in `os_upgrade_stops`, so that no device skips it. For example `{"19": "19.4"}`.
5. Before the next release: delete `signing-root.pem`, and do steps 3, 4 and 5 above with the new root.

A device that did not install this one update before the old signing certificate ends can only be updated by visiting it.

## When something goes wrong

| | What to do |
|---|---|
| The build says "within 760 days" | The signing certificate is too old. Steps 3 and 4. Upstream uses the same limit, so that an update can still be installed two years after it was made. |
| The build says "is missing in the environment" | Step 4. |
| The build says "was not issued by the root" | The certificate comes from another root than `power-pilot/pki/keyring.pem`. Use the right USB stick. Or `signing-root.pem` is still there after a [change of the root](#a-new-root-when-the-old-one-is-lost): delete it. |
| The signing key may have leaked | Steps 3 and 4 at once. The old certificate stays valid on devices until it ends; there is no list of withdrawn certificates. A thief also needs to change our version file or have access to the device, so protect that repository first. |
| The signing certificate ended | Devices keep working, but refuse updates signed with it. Sign them again: `scripts/sign-bundle.sh`. |
| Someone lost the root key or its passphrase | Bring a [new root](#a-new-root-when-the-old-one-is-lost) to the devices, soon. |

Check a certificate at any time:

```sh
pki/create-pki.sh check release.pem release.key power-pilot/pki/keyring.pem
```
