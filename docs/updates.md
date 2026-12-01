# How updates reach a Mac

| Change | What the installed app downloads | When the change applies |
| --- | --- | --- |
| Person-details confidence thresholds, minimum usable face size, age margin, adult-content threshold and borderline review fraction, person confidence, skin thresholds or minimum skin-region area | The configuration JSON from this repository's main branch. | The next scan after a successful refresh. Optional checking at launch uses the same path. |
| A new filter, a Swift bug fix, weights or a codec change | The release ZIP and its detached Ed25519 signature. | The installed copy verifies and stages the new bundle, then restarts. |
| NSFW Block, skin or person coverage, model size and regional treatment chosen in the app | Local preferences. | The next scan, including **Run again with current settings**. |

## Publishing a tuning adjustment

Edit [Configuration/filter.json](../Configuration/filter.json), increment its revision and keep values within the bounds in [Settings.swift](../Sources/Settings.swift). The configuration is plain data. It cannot introduce code, URLs, model names or paths. A client accepts a supported schema with a higher revision, persists it in Application Support and snapshots the effective policy per job. A lower revision is ignored. To restore an earlier threshold, publish it with a new, higher revision. Every exported diagnostic report contains the exact effective values.

Configuration-only commits refresh the GitHub reference without starting an app build. An installed user can select **Refresh configuration** to obtain the adjustment immediately. A later app build includes the current configuration for offline first launch.

## A one-line Swift change

Compiled changes currently use the full verified archive. A binary delta can also reduce the download for those changes. Sparkle can generate a patch for a specific pair of releases and use its signed appcast to select it. Adopting this route would require a stable update-signing key and verification of patching, fallback and rollback across supported macOS versions. The savings depend partly on whether the SDK rebuilt the compiled Core ML files.

An alternative compatible with the release Mac’s signing key would ship a signed archive of changed bundle files. The installer would validate the previous bundle, clone it to a staging directory, apply only the signed file changes, check the resulting bundle and fall back to the full ZIP when the source does not match. Both approaches still install a complete, verified application bundle. The JSON channel already avoids the app download and restart for routine tuning. [Sparkle publishing and delta generation](https://sparkle-project.org/documentation/publishing/)

## What the release checks

The self-hosted Mac verifies the packaged application and signs the repository, version and SHA-256 of the exact ZIP. Its signing key lives at `~/Library/Application Support/FilterOnlyRelease/ed25519.key` with owner-only permissions. Back up this key securely before replacing the runner. Installed versions trust its bundled public key. Restoring the same key preserves update continuity. A different key requires a fresh manual installation. The private release is published after both assets upload. The app uses read-only GitHub access from Keychain and verifies the signature before extracting the archive. [Verification workflow](../.github/workflows/build.yml)
