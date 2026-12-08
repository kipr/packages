# KIPR packages

The signed APT repository for KIPR's Wombat packages on Raspberry Pi OS 13 (Debian trixie, arm64). It replaces the Git LFS package store in `wombat-os`.

There is no server and nothing is stored in git but a manifest. `packages.txt` lists a download URL and a sha256 for each `.deb`, normally a GitHub Release asset of the package's own repository. On every push to `main`, the workflow downloads those files and checks their hashes. It then builds a fresh repository with `reprepro` and signs it. Next, it runs `apt-get update` against the result in a `debian:trixie` container, so a signature that Debian 13's apt would reject fails the build. If every check passes, it publishes to GitHub Pages. Pull requests run the same build and apt check with a throwaway key, so a bad URL or hash shows up before merge.

## Publishing a package

Release the `.deb` from the package's own repository as usual. Then edit that package's line in `packages.txt`, changing the URL and the hash, and merge. To get the hash, run `curl -sL <URL> | sha256sum`. To roll back, revert the line. The repository keeps one version of each package, and removing a line removes the package.

## Using it on a Wombat

```sh
sudo curl -fsSLo /usr/share/keyrings/kipr-archive-keyring.pgp https://kipr.github.io/packages/kipr-archive-keyring.pgp
sudo curl -fsSLo /etc/apt/sources.list.d/kipr.sources https://kipr.github.io/packages/kipr.sources
sudo apt update
sudo apt install kipr-archive-keyring botui
```

In an image build, it's better to copy both files in from a checkout of this repository (`keyring/` and `client/`) than to download the key at build time.

## One-time setup

**Signing key.** Generate the key on a trusted machine, not in CI. The primary key only certifies. A separate signing subkey is the only part CI ever sees, so the primary can stay offline and can replace a leaked subkey without changing what devices trust.

```sh
export GNUPGHOME=$(mktemp -d)
gpg --quick-gen-key "KIPR APT Repository <EMAIL>" ed25519 cert never
FPR=$(gpg --list-keys --with-colons | awk -F: '/^fpr/{print $10; exit}')
gpg --quick-add-key "$FPR" ed25519 sign 3y

gpg --export "$FPR" > keyring/kipr-archive-keyring.pgp                # commit this
gpg --armor --export-secret-keys "$FPR" > kipr-apt-primary.asc        # store offline, e.g. the password manager
SUB=$(gpg --list-keys --with-colons "$FPR" | awk -F: '/^sub/{s=1;next} s&&/^fpr/{print $10; exit}')
gpg --armor --export-secret-subkeys "${SUB}!" > signing-subkey.asc   # goes into the GitHub secret, then delete
```

Leave the passphrase empty for the subkey export, or CI can't use it. The ed25519 keys and SHA-512 signatures that current GnuPG produces are what Debian 13's `sqv` expects. It has rejected SHA-1-bound keys since February 2026.

**GitHub.** In *Settings → Pages*, set *Source* to *GitHub Actions*. Then open *Settings → Environments → github-pages* and add a secret named `APT_SIGNING_KEY` holding the contents of `signing-subkey.asc`. As an environment secret, it is only released to jobs that deploy from `main`. Pages for this repository needs it to be public, unless the org's plan allows Pages from private repositories.

**Custom domain (recommended).** Point devices at a KIPR name such as `apt.kipr.org` rather than `kipr.github.io/packages`. Add a CNAME record for it pointing at `kipr.github.io`, enter it under *Settings → Pages → Custom domain*, and update `URIs:` in `client/kipr.sources`. Hosting can then move without touching devices in the field.

**Rotating the subkey.** Before it expires, add a new signing subkey with the offline primary key and export the public key again to `keyring/kipr-archive-keyring.pgp`. Bump `keyring/VERSION`, replace the secret, and merge. Devices receive the new key as a `kipr-archive-keyring` upgrade.

## Running it locally

```sh
sudo apt install reprepro sqv curl gpg
scripts/build.sh /tmp/site                    # needs the signing key in your gpg keyring
sudo scripts/test-apt.sh /tmp/site            # on a trixie machine
```
