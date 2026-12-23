### English · [Русский](FORKING.ru.md)

# Forking the Build

[← README](README.md) · [Building](BUILDING.md)

A fork builds and publishes its own releases with the same workflow ([BUILDING.md](BUILDING.md#github-actions)). Its routers update from the fork's own releases. This page lists what follows the fork by itself, what the fork sets in its repository settings and what it changes by hand.

## 1. Set up GitHub Actions

* Enable Actions in the fork. The repository also carries OpenWrt's own CI workflows (`kernel.yml`, `packages.yml`, `toolchain.yml`, `github-release.yml`, …), meant for openwrt/openwrt: disable them (*Actions → workflow → ⋯ → Disable workflow*, or `gh workflow disable <file>`), otherwise pushes and `v*` tags trigger them.
* Enable immutable releases: *Settings → General → Releases → Enable release immutability*. The release notes say the release is immutable, and the workflow warns when it is not.

## 2. What follows the fork by itself

* **Update check:** the image records the repository it was built from (the workflow's repository, or the `origin` remote of a local build) in `/etc/a5v4_release`, and the routers check that repository's releases; nothing in `a5v4.config` names a repository. A local build from a tree without a GitHub `origin` records none, and its routers have nothing to check: pass `A5V4_REPO=<owner>/<repo>` to `build.sh`.
* **`release.json`, the image links and the attestation commands** of a release name the fork's repository.
* **The updater package** `fwupdate-<tag>.tar.gz` is built from the fork's tree and signed with the fork's key; its address and SHA256 are in the fork's `release.json` (`updater`). A router takes an updater package only from its own repository's releases and only with a key in its image, so the fork's routers take the fork's package only.
* **`rollback_min` in `release.json`:** the workflow input of that name (`--min-target`) is a full tag; the default `v25.12.7-a5v4-r1` names this project's tag, so a fork with its own tags sets the input to its own oldest tag it supports and puts that tag into `CONFIG_FWUPDATE_ROLLBACK_MIN` of its `a5v4.config`. Release entries in `release.json` list only the fork's releases; rollback offers the older ones among them.
* **The build id** `a5v4` (`CONFIG_FWUPDATE_ID`) is part of the tags and of the tag pattern the updater and the workflow's `Choose release tag` step check; a fork that keeps the tag format keeps it. A fork that wants its own id changes `CONFIG_FWUPDATE_ID`, the tag pattern in `.github/workflows/build-a5v4.yml` and `fwupdate-sign-test.yml`, `CONFIG_FWUPDATE_ROLLBACK_MIN`, the workflow's `rollback_min` default and the `--id` of the release script call.

## 3. Repository settings

*Settings → Secrets and variables → Actions*. A fork does not inherit them from this project.

* **Secret `FWUPDATE_SIGN_KEY`** and **your own keys** for the self-update of the updater: make usign key pairs ([`luci-app-fwupdate/README.md`](package/a5v4/luci-app-fwupdate/README.md#signing-and-the-keys)), put the two public lines into `CONFIG_FWUPDATE_PUBKEYS` in `a5v4.config`, and the working secret key into `FWUPDATE_SIGN_KEY`. Check them with *Actions → Test signing the updater package*. Until then the releases go out without the updater package (the workflow says why) and the routers run the updater of their image; the update check and the update itself work as before.

## 4. What to change by hand

* `README.md` and `README.ru.md`: the download links and badges and the discussion links.
* `BUILDING.md` and `BUILDING.ru.md`: the repository in the `gh attestation verify` and `gh release verify-asset` examples.

## 5. Release tags

The tags keep the format `vX.Y.Z-a5v4-rN`, which the routers' update check expects. The workflow numbers a release after the newest such tag in the fork, so a fork that has this project's tags continues their numbering. A tag of this project and the same tag of a fork are different images, and a router that has one of them is not offered the other as an update.
