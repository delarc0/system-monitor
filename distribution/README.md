# System Monitor: distribution

`./scripts/release.sh` is the whole pipeline. This file is what it can't do for you.

The feed is GitHub Pages (`delarc0.github.io/system-monitor/appcast.xml`, set as `SUFeedURL` in `project.yml`). Zips live on GitHub Releases.

## First-time setup

`./scripts/release.sh --check` reports what is missing. The Sparkle key is done (below); the rest is per Mac.

1. Signing: sign in to Xcode as the team's account holder (Settings > Accounts). Nothing else. The export signs as Developer ID through Apple's cloud signing, so no local certificate is needed. `--check` can't see this; the archive step fails if it's missing.
2. Save the notary profile with `xcrun notarytool store-credentials AC_NOTARY --apple-id <apple-id> --team-id <team-id>`. Substitute the release account and team, and enter the app-specific password when prompted.

Keep the Sparkle signing key in the login keychain under `--account system-monitor` and store a secure backup separately. Existing installations trust the matching public key. To restore the signing key on another release Mac, use `generate_keys --account system-monitor -f <backup-file>`.

Versions from 0.5.0 check for updates automatically. The panel shows an available update and brings the Sparkle prompt forward when clicked.

## Cutting a release

```bash
./scripts/release.sh 0.5.2             # test, build and stage, pushes nothing
./scripts/release.sh 0.5.2 --publish   # the same, then ship it
```

Use a higher version than the current one. The script tests the source, passes the new version and build to Xcode, and checks both in the exported app. The tracked version and feed change only after signing succeeds. If archiving or signing fails, retry the same version. Successful local staging leaves the changes uncommitted. Follow the staging output to undo those changes before publishing.

`--publish` requires main to include the latest remote commit and the version to be unused. It pushes main, creates the GitHub Release from that commit, then publishes the appcast. If a publish stops partway through, check the release commit, tag, uploaded archive and feed before resuming the missing step. Reuse the exact signed archive for that version.

The script waits up to ten minutes for the URL in the exported app to serve the signed feed byte for byte. Let that check finish before pushing a demo or other change to `gh-pages`. A later push can cancel the deployment. If the check times out, the GitHub release already exists. Check the [Pages deployment](https://github.com/delarc0/system-monitor/actions) and verify the feed again from the release commit with `curl -fsSL https://delarc0.github.io/system-monitor/appcast.xml | cmp distribution/appcast.xml -`. A match produces no output.

## Homebrew

After publishing, download the release ZIP and compare its SHA-256 with the signed archive you shipped. Update `version` and `sha256` in the [Homebrew cask](https://github.com/delarc0/homebrew-tap/blob/main/Casks/system-monitor.rb). Run `brew style` and `brew audit --online --cask` on the updated cask before pushing the tap. Check `brew livecheck --cask delarc0/tap/system-monitor` against the published version. The app still handles its own updates through Sparkle.
