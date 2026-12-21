# ROCK Pi 4B+ · Diskless Alpine from the CLI

For the Alpine 3.25.1 **tools** release candidate with `rockpi4-tools` 0.5.0-r0. Start with a verified image on microSD or an already installed eMMC. The root filesystem runs in RAM. **You can save settings and packages without repartitioning.**

## 1. Identify the running system

Use HDMI and a keyboard or UART2 (1500000 baud, 8N1, no flow control). On first boot log in locally as `root` with no password. Set one before enabling remote access. Run commands one at a time; stop on errors.

```sh
passwd
cat /etc/apk/repositories
cat /sys/block/loop*/loop/backing_file
```

The local `apks` directory and `boot/modloop-rockpi4` must both be under `/media/mmcblk1p1/` for SD or `/media/mmcblk0p1/` for eMMC. Stop if they disagree or identify the wrong medium. The tools are in the offline repository, not preinstalled:

```sh
apk --no-network add rockpi4-tools
rockpi-config --help
rockpi-config info
rockpi-config --json interfaces list
```

`rockpi-config` alone opens the menu. The interface list shows next-boot selections, not live hardware. For scripts put `--json` first. Check the exit status (0 success, 2 usually usage, any nonzero means stop). JSON contains `ok`, `exit_code` and diagnostic text in `output`; don't parse that text as a stable schema.

**Installing to eMMC instead?** Stop here. Keep the installer SD pristine and read-only. With `SHA` set to the independently trusted **raw `.img`** SHA-256, `rockpi-config storage install check "$SHA"` checks without writing. Installation is a separate destructive operation: follow the tools' `INSTALL.md` for verified backups, target CID and separate backup-GPT authorization. Never use `--yes` for installation. RAM settings don't transfer. After a verified install, shut down, disconnect power, remove SD and repeat step 1 on eMMC alone.

## 2. Save settings and packages on the chosen medium

Choose a hostname for this fresh installation. The CLI writes `/etc/hostname`; `hostname -F` applies it to the running system so the first LBU archive uses the intended name. Do not use this sequence to rename an installation with an existing archive. Review each preview before running its matching `--yes` command. Each invocation checks the current system again; a preview does not lock the plan.

```sh
rockpi-config hostname set rockpi-01 --dry-run
rockpi-config hostname set rockpi-01 --yes
hostname -F /etc/hostname
hostname
rockpi-config lbu setup --dry-run
rockpi-config lbu setup --yes
rockpi-config apk-cache setup --dry-run
rockpi-config apk-cache setup --yes
rockpi-config apk-cache status
```

Alpine local backup (LBU) saves a configuration snapshot, including the requested package list. The APK cache holds package files needed early in boot. Require `Configured:` with the boot partition's `cache` directory. Keep the local repository and any exact additional stable mirror URLs in `/etc/apk/repositories`. A one-time `apk -X` does not save a URL.

```sh
apk cache download
rockpi-config lbu status
rockpi-config lbu commit --dry-run
```

Review the destination and changes. Status is advisory: even an empty report can miss changes. Commit saves the **full overlay**, not just the listed files.

```sh
rockpi-config lbu commit --yes
```

Require successful archive and `/etc/fstab` verification. If it fails, inspect the medium before retrying or rebooting; a write may already have occurred.

## 3. Prove offline restoration

Run `poweroff`, wait for shutdown, disconnect power and network, then power up on the chosen medium. Log in with the saved password. Repeat the media checks and run:

```sh
hostname
apk info -e rockpi4-tools
rockpi-config apk-cache status
```

Expect the chosen name, a successful package check and the same configured cache. Check each extra package by name. **Stop here** if you only need configuration and package restoration.

## 4. Optional: keep live files on ext4

Back up the whole medium independently. Use a trusted local maintenance session, stop writers and other sessions, and work from `cd /`. Keep writers stopped through reboot and verification. Never use the recovery SD for this.

- **Unused space on a fresh system:** run `rockpi-config storage create --dry-run`. This plans a second partition on the boot medium. Verify the device and range. Only if you intend to format that space immediately, replace `TOKEN` in `rockpi-config storage create --confirm TOKEN` with the exact value after `CONFIRM`. A changed token requires a new review. If already provisioned, skip creation.
- **Existing files after reinstall:** do not format or migrate over them. Run `rockpi-config storage inspect`, then `rockpi-config storage adopt --dry-run`. Verify ownership and account IDs. To reattach the reviewed trees use `rockpi-config storage adopt --confirm TOKEN` with that plan's token, then skip to the commit below. `storage detach` only reports removal requirements.

For a **first migration** to empty ROCKDATA, leave partition 2 unmounted and `/mnt` empty. This example copies `/home` and `/data` to ext4 immediately and configures mounts for the next boot:

```sh
rockpi-config storage status
rockpi-config persistence enable home data --dry-run
```

Review the complete selection before applying. Later, to add `srv` or `root`, keep verified existing mounts online and request only the new names.

```sh
rockpi-config persistence enable home data --yes
```

After migration or adoption, inspect `cat /etc/fstab`, repeat the LBU review and commit in step 2, then cold-boot offline as in step 3. **Before starting applications**, run:

```sh
rockpi-config persistence status
rockpi-config --check
```

Status shows configuration. `--check` (also `rockpi-config persistence verify`) must exit 0 for all managed directories to be live on the intended read-write ext4 storage. It also returns nonzero if none are configured. A writable path can still be RAM. If expected mounts fail, keep writers stopped, preserve any RAM-only files and inspect `mount`, `df` and `/etc/fstab` before recovery. Do not reformat.
