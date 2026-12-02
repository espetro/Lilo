# Fork releases

The espetro/Lilo fork publishes two builds of its `develop` branch, so its changes can be used before upstream reviews them.
They exist only on the fork and are never sent upstream: nothing in them, the `fork:` commits included, belongs in a pull request to Alexays/Lilo.

| | Fork beta | Fork release |
|---|---|---|
| Workflow | `beta.yml` | `release-fork.yml` |
| Trigger | every push to `develop` | a `v<semver>-<date>-<iter>` tag |
| Tag | `beta-N` (the run number) | `v0.21.0-2026.12.02-1` |
| Release | prerelease | full release |
| Identity | `fr.arouillard.lilo.beta` | `fr.arouillard.lilo` (production) |
| Install | beside the installed Lilo | over it, as a drop-in replacement |

## The dated production release

A `v<semver>-<date>-<iter>` tag (for example `v0.21.0-2026.12.02-1`) builds the Release configuration with `LILO_FORK_RELEASE=1` and publishes a full GitHub release.
The iteration counts the builds of one day, starting at 0, so a day can hold several.
The app keeps the production identity (bundle id `fr.arouillard.lilo`, data folder `~/Library/Application Support/Lilo`), so it replaces an installed Lilo instead of sitting beside it: same spaces, same agent socket, same preferences.
The version string carries the date and the iteration as build metadata (`0.21.0+2026.12.02.1`), so two releases compare by date and then by iteration, and What's New keys on the base version alone.
The tag is never a bare `v<semver>`, so upstream's `release.yml` (gated to Alexays/Lilo) can never fire on it, and `beta-N` never matches it.

The build is ad-hoc signed and not notarized, like the beta: see [Unsigned](#unsigned) below.
It cannot update itself through Sparkle, whose key the fork has not; it watches the fork's plain release feed instead, and the Settings row offers the newer release's page.

To publish one:

```
git tag v0.21.0-2026.12.02-0 <commit on develop>
git push origin v0.21.0-2026.12.02-0
```

The workflow refuses a tag that is not on `develop`.

To build one locally (this builds, it does not install or launch anything):

```
LILO_FORK_RELEASE=1 LILO_FORK_VERSION=0.21.0+2026.12.02.1 LILO_FORK_TAG=v0.21.0-2026.12.02-1 make release-archive
```

## The beta

[`.github/workflows/beta.yml`](../.github/workflows/beta.yml) runs on every push to `develop`, and by hand from the Actions tab (workflow_dispatch), and only in espetro/Lilo.
It builds the Release configuration with `LILO_BETA=1`, packages it with `make dmg` (a zip of the app if dmgbuild fails), and publishes a new GitHub prerelease tagged `beta-N`, where N is the workflow run number: it only grows, so every build stays addressable and none is overwritten. The newest 10 are kept.
The release notes carry the commit SHA and the build date.
The tag is `beta-N`, never `v*`, so the upstream release workflow, which also checks the repository, can never fire on it.

Download `Lilo-Beta.dmg` (or `Lilo-Beta.zip`) from the newest [`beta-N` release](https://github.com/espetro/Lilo/releases) (the list is ordered by date).

## Unsigned

Both builds are ad-hoc signed: no Developer ID, no notarization, no secret.
macOS refuses them on first launch.
Either right-click the app and choose Open (on macOS 15 and later, then Open Anyway in System Settings, Privacy & Security), or remove the quarantine flag:

```
xattr -dr com.apple.quarantine "/Applications/Lilo Beta.app"
xattr -dr com.apple.quarantine "/Applications/Lilo.app"
```

Because the signature is ad-hoc, macOS may ask again for camera, microphone and keychain access after each update.

## The beta's own identity

The beta never shares anything with an installed Lilo:

| | Lilo | Lilo Beta |
|---|---|---|
| App | `Lilo.app` | `Lilo Beta.app` |
| Bundle id | `fr.arouillard.lilo` | `fr.arouillard.lilo.beta` |
| Data folder | `~/Library/Application Support/Lilo` | `~/Library/Application Support/Lilo-Beta` |
| Power helper daemon | `fr.arouillard.lilo.power` | `fr.arouillard.lilo.beta.power` |

The agent socket, the keychain items and the preferences follow the same identity (`BuildIdentity.swift`).
Both can run side by side, and `Lilo Beta.app` can sit next to `Lilo.app` in `/Applications`.
Both still offer to be the default browser: pick one.

It cannot update itself through Sparkle: the build has no Sparkle public key, so no update check starts and no appcast is read.
Instead, `BetaUpdateChecker` reads the fork's GitHub releases list once on launch (the URL lives in `LILOBetaUpdateFeedURL`, set by `scripts/build-app.sh` when `LILO_BETA=1` or `LILO_FORK_RELEASE=1`) and compares the newest tag of its own scheme with the one the workflow stamped into this build (`LILOBetaTag`; an unstamped local build keeps the tag its first check saw).
A beta build tracks the `beta-N` tags, a dated release the `v<semver>-<date>-<iter>` ones, so neither ever hides the other.
When a newer one exists, the Update channel section of Settings > General shows a row that opens its release page; the download and install stay manual.
That section's channel selector (Stable / Beta) turns the feed check off and on, and its Beta feed URL field overrides the compiled-in `LILOBetaUpdateFeedURL` at runtime, so another fork's beta can point at its own releases; emptying the field restores the built-in feed.
A build without a feed (an upstream release Lilo) hides the whole section.
To find which build has a bug, try the previous N.

## How they are built

`scripts/build-app.sh` builds the beta when `LILO_BETA=1` is set (the workflow sets it).
That sets the `.beta` bundle id suffix, the name `Lilo Beta`, an empty `SPARKLE_PUBLIC_ED_KEY`, the `BETA` Swift condition `BuildIdentity` reads, and no hardened runtime, whose library validation rejects the ad-hoc signed Sparkle framework.
`LILO_FORK_RELEASE=1` builds the dated release instead: the production identity, the version from `LILO_FORK_VERSION` and the tag from `LILO_FORK_TAG`, the same empty Sparkle key and the same missing hardened runtime.
A step of each workflow checks those results in the built app and fails the run before anything is published.

To try it locally (this builds, it does not install or launch anything):

```
LILO_BETA=1 make release-archive
```

`workflow_dispatch` is only listed by GitHub once the workflow file is on the default branch; until then the push to `develop` is the trigger.
