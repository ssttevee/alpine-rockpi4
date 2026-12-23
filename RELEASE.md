# Build a local release

Use Linux x86-64 with Git, Python 3.9+, Bash, GNU tar, Docker, network access and enough space for a Linux build. The package pin is `42bc7e35fb5c4880318d7ed3994d3f2bd23bf83d` in `ssttevee/alpine-linux-packages`. **Do not assume it is public.** With a local repository containing this commit, make a separate clean checkout once:

```sh
git clone --no-local ../alpine-linux-packages ../rockpi4-pinned
git -C ../rockpi4-pinned checkout --detach 42bc7e35fb5c4880318d7ed3994d3f2bd23bf83d
export BOARD_REPO="$PWD/../rockpi4-pinned"
```

`BOARD_REPO` must be clean at that exact commit. The wrapper fetches only the pin into scratch and executes that copy. Without the override it tries the HTTPS upstream, never another branch or a fallback revision. The image assembler runs from a temporary clone of this repository's **committed HEAD**, not working-tree edits. Commit intended changes before making a release.

```sh
./build-release.sh --check                     # resolve only; no compilation
./build-release.sh                             # Alpine 3.25.1, native linux-lts 7.3.9-r0
./build-release.sh 3.24.4                      # Alpine 3.24.4, tagged linux-lts 6.18.60-r0
./build-release.sh --kernel current 3.24.4     # optional override for 3.24 only
```

Builds default to **3.25.1**, `lts` and image revision `0`. `ALPINE_VERSION`, `KERNEL_TRACK` and `IMAGE_REVISION` override those defaults; explicit arguments take precedence. For `lts`, the `alpine-release` and `linux-lts` commit fields identify the same peeled aports release tag, not the last commit to change each package. Review the tag and both recipes before updating `alpine-3.25.lock.json` or `alpine.lock.json`. A tag name alone is not a signature. The reviewed commit is the trust anchor.

Only Alpine 3.24 supports `current`, a separately reviewed kernel recipe pinned by `current.lock.json`. Selecting `current` without specifying 3.24 fails rather than changing the release. Only an explicit current-track update proposal queries the signed edge index. The image scripts always use the Alpine release tag.

**Security and scope:** the default kernel does not follow later stable security updates. Compare `apk policy linux-lts` on an aarch64 Alpine system using the intended stable repositories and consult Alpine security advisories. Review a newer point release before deploying if fixes are needed. The Docker base, build dependencies and signed main/community packages still move. This does not pin all userspace packages or guarantee byte-identical builds. Do not reuse a later branch kernel APK for a tagged build.

Each release gets a **new** directory under `output/releases/` (override with `--output DIR`). For Docker on another host, `HOST_RELEASE_OUTPUT` must be the absolute daemon path to that same shared directory, not the checkout. The wrapper sets the existing container launcher's `HOST_PROJECT` and `BOARD_INPUT` to isolated per-build paths. Use trusted storage only.

Example stem: `alpine-rock-pi-4b-plus-3.25.1-aarch64-lts-7.3.9-r0-img0`. Use `--revision 1` for another build of that combination. Existing destinations are never reused. The manifest is moved last; discard interrupted sets without it. Keep `.img.gz`, `.img.gz.sha256`, `.img.sha256`, `.THIRD-PARTY-NOTICES.txt` and `.manifest.json` together. The wrapper rehashes compressed and decompressed bytes, checks both original sidecars, kernel release, source and APKs, and updates sidecar filenames. The manifest checks the mkimage aports commit against the reviewed point release, adds the board pin, track, image revision, input origin and public-key hashes, and retains the builder's boot-file digests. Verify compressed bytes with `sha256sum -c NAME.img.gz.sha256` from that directory; the raw checksum applies after decompression. These records are not signatures, hardware qualification or permission to redistribute firmware.

## Reuse verified components

```sh
./build-release.sh --save-input .cache/board-lts
./build-release.sh --revision 1 --board-input .cache/board-lts \
  --input-manifest output/releases/alpine-rock-pi-4b-plus-3.25.1-aarch64-lts-7.3.9-r0-img0/*.manifest.json
```

Use a new cache directory and a separately trusted prior manifest. Add `--check` to the second command for verification without assembly. The pinned package interface builds three components by default. Use `--with-tools` on both build and reuse commands for a separate `-tools` artifact with five board inputs. The extra pair is `rockpi4-tools` and `rockpi4b-plus-ucm`; direct package builds select it with `ROCKPI4_WITH_TOOLS=1`. All five APKs and signer keys must match the trusted release manifest. A direct assembly manifest without key hashes is insufficient for this mode. Reuse is explicit, as a complete set of runtime APKs and their public keys; never import signing secrets or kernel work volumes. No automatic filename-based or partial cache hits. The wrapper matches APK digests, package metadata, signer names, architecture and release, then runs offline `apk verify`. Externally supplied binaries are marked `external`: the board commit identifies the resolver and expected recipes, not a proven build origin. Development keys alone establish no publisher identity. Rebuild after recipe or signing changes. Only disposable container signing is used; no upload or flash step exists.

## Propose an update

```sh
./update-version.sh 3.25.1
./update-version.sh 3.24.4
./update-version.sh --kernel current 3.24.4
```

JSON on stdout contains proposed stable lock contents and, for `current`, a separate proposed current lock. Nothing is accepted, written or built. Review the actual recipe commits, kernel configuration and independent bootloader and firmware pins in the package repository. Test changes there, qualify matching artifacts on hardware, then separately review a new full package commit pin here. Never redirect a proposal over a lock.

## Tests

`python3 -B release/test_release.py -v` uses `BOARD_REPO` (default sibling `../alpine-linux-packages`) and upstream release tags. Set `TEST_INPUT` and `TEST_MANIFEST` to a trusted export and corresponding original assembly manifest alongside its image and sidecars; select the matching `KERNEL_TRACK`. For current, `TEST_REPLAY` can point to the image Git checkout at the exact source revision of that assembly. This replays real package and assembler outputs in place of compiling or assembling, with real checkout, verification, output isolation and full image readback. Tests do not boot or flash anything.

## Distribution

For the proposed downloadable build, use `./build-release.sh --with-tools --revision 6 3.25.1`. The artifact ends in `-img6-tools`; check `firmware_profile` is `distribution` in its manifest. This is the default with or without tools. Older builds used `-dist` for this profile and no suffix for full firmware. Do not infer the profile of an existing image from its name or rename old checksums.

For local use only, `./build-release.sh --with-tools --full-firmware --revision 6 3.25.1` selects `full` and adds `-full-fw` after the optional `-tools` suffix. The lower-level `run-in-container.sh` also defaults to `distribution`; set `ROCKPI_FIRMWARE_PROFILE=full` explicitly for that launcher only. Its development filenames do not distinguish profiles. Do not distribute full-profile images or updates as substitutes.

The distribution profile omits 23 paths listed in `distribution.sh` before signing the modloop. Eleven legacy peripheral files lack confirmed source or an alternative grant. Adaptec Starfire, Edgeport, TI 3410/5052 and WhiteHEAT adapters can require additional firmware. Twelve SDIO NVRAM text paths for other boards or chip variants have unclear coverage under object-code-only terms. These include the generic BCM43456 text. The drivers, ROCK Pi 4B+ AP6212 configuration and board Bluetooth patch are retained.

Use a full local build if the omitted files are required at boot; a runtime APK install is not a persistent modloop change. A local `update-kernel` regeneration can restore the standard Alpine selection. Verify any redistribution artifact independently, including its initramfs and bundled APKs.

Keep `NAME.THIRD-PARTY-NOTICES.txt` beside the image. It contains the board Bluetooth firmware notices, not an inventory of all software in Alpine. Compare its SHA-256 with `notices.sha256` in the manifest. The same three files are readable on the FAT partition under `licenses/rockpi4b-plus-firmware/`; `license_files` records their individual hashes. Rebuild older images to include them. Do not modify or unpack and republish the firmware without its terms.

The [Yocto firmware recipe](https://github.com/JeffyCN/meta-rockchip/blob/1f400d35046c73d96e3d89c2d16be9a897a38abd/recipes-kernel/rkwifibt-firmware/rkwifibt-firmware.bb) identifies the AP6212A1 Bluetooth package and [Rockchip binary terms](https://github.com/JeffyCN/meta-rockchip/blob/1f400d35046c73d96e3d89c2d16be9a897a38abd/licenses/LICENSE.rockchip). Its source contains the identical AP6212A1 file, but another chip directory uses the same basename. The packaging evidence is not a separate grant from the original chip vendor. Keep the unmodified binary, complete notices and disclaimer, observe the restrictions on endorsement and reverse engineering, and retain the repository BSD notice as well.

Before any public release, inventory the exact APKs and embedded files, supply all other applicable notices, and provide corresponding sources including configuration, patches and build scripts for covered components. Include the kernel, bootloader, initramfs utilities and offline APKs in this check. Do not publish a build cache, private signing material, or an image captured from a configured board.
