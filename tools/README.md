# Optional rockpi4-tools APK

This local `noarch` package is not part of the image or its boot repository.
It installs two commands, their private shell sources and the license. No
install hooks, triggers, services, trust keys, kernel or bootloader. Installing
it pulls in the Alpine staging toolchain even if you only use `rockpi-info`.

## Build and test

From the checkout root, run `sh tools/test.sh` with Docker and network access.
The disposable Alpine 3.25 container receives only the named sources, no host
mounts or devices. It creates a temporary signing identity, verifies the APK
and index, installs the APK with signature checks, compares the installed
helpers to the checkout, checks the file list and commands, generates an init
script and exercises staging refusals through an invalid repository index.
Use a Docker filesystem with at least 8 GiB free for the scratch-space gate.
Nothing is exported. This does not build a working kernel set or test a board.

To keep a local build, run as an unprivileged Alpine user with `abuild` and
signing already configured, using an empty, dedicated package root:

```sh
sh tools/build.sh "$HOME/packages-rockpi4"
```

The output is under `local/<builder-arch>/` there. The build copies the
canonical scripts from this **working tree** into a temporary port and runs
`abuild checksum` there. Review the checkout first: those checksums don't
establish provenance. Bump the recipe revision when distributing changed
sources. To opt in, use `apk add /absolute/path/rockpi4-tools-0.1.0-r1.apk`
with an independently authenticated signer and the matching Alpine `main`
and `community` repositories. The versioned `cpio>=2.15` dependency selects
GNU cpio rather than the unversioned virtual provider.
Do not bypass trust checks. The test signer is disposable, not a release key.

## Commands

`rockpi-info` reads the device-tree model (unknown if absent), Alpine release,
running kernel and architecture, and matching MMC and modloop mounts. In a
container the kernel belongs to the host. Mounts do not prove ROM boot order,
loader provenance or release integrity.

`rockpi-update-kernel` accepts only `stage` and help. Follow the
[standalone staging requirements](../UPGRADING.md#standalone-kernel-staging-experimental)
including the separate authenticated boot and board repository keys. Use a
clean same-branch disposable builder **without live media attached**: the
builder's APK trust set is carried into the initramfs. Use an unprivileged
account, a copy of the boot repository, private disk-backed Unix scratch and
a nonexistent output path on that disk. The wrapper passes the four paths
unchanged to `stage-kernel.sh`; it cannot tell whether a path points at live
storage. Alpine package downloads may require network access.

```sh
TMPDIR=/work/scratch rockpi-update-kernel stage /media-copy/apks /repo/v3.25/board /repo/keys /work/new
(cd /work/new && sha256sum -c SHA256SUMS)
```

Discard partial output on failure. Successful staging uses a fresh modloop
key and produces only a partial boot tree, not an authenticated release,
branch migration, rollback, or installable image. Never overlay it on a card.
