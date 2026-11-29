# Latchkee

KeePass (KDBX 4) client for macOS.

Latchkee opens local KDBX 4.0 and 4.1 databases, unlocks them with Touch ID, searches entries in memory, and copies secrets so that clipboard history tools and your other devices don't keep them. It runs in the App Sandbox and makes no network calls. The design is in [docs/designs/latchkee.md](docs/designs/latchkee.md).

## Requirements

- macOS 14 Sonoma or later.
- To build: Xcode with Swift 6.1 or later, and [XcodeGen](https://github.com/yonaskolb/XcodeGen) if you change `project.yml`.

## Install

Download `Latchkee-X.Y.Z.dmg` from the [latest release](https://github.com/ram-govi/latchkee/releases/latest), open it, and drag Latchkee to Applications. The disk image is signed with Developer ID and notarized by Apple, and the release notes list its SHA-256.

## What it doesn't do

- No browser extension or local server (KeePassXC-browser, KeePassHTTP).
- No KeePass 1.x (`.kdb`) files, KDBX 3.1 files, or the Twofish cipher. Latchkee says what the file uses and how to convert it.
- No sync or merge: an outside change is detected, and you choose to reload or save a copy.
- No network calls, update checks, or telemetry. New versions are downloaded by hand.
- No Quick Look or "Open With" for attachments, which would leave decrypted copies on disk.

## Building and testing

The code is a Swift package (`Sources/`, `Tests/`) and an Xcode app target (`App/`).

```bash
swift build
swift test
```

Before pushing, run what CI runs: a clean build that fails on warnings, all tests (including the mutation fuzzing), the coverage gates, and the app build.

```bash
scripts/ci-local.sh
```

The app project is generated from `project.yml`. After changing it, regenerate and commit the project, because CI builds the committed one:

```bash
xcodegen generate
```

To build the signed app in Xcode (Touch ID needs the `keychain-access-groups` entitlement, so it needs a team), copy `scripts/Signing.local.xcconfig.example` to `scripts/Signing.local.xcconfig` and set `DEVELOPMENT_TEAM` to your Apple team ID. That file is gitignored. Without it, Xcode has no team to sign with; CI builds with signing turned off.

Test databases in `Tests/LatchkeeCoreTests/Fixtures/` use the master password `test` unless their README row says otherwise. They hold test data only; never put real secrets there.

## Making a release

`scripts/release.sh` builds a Developer ID–signed, notarized, stapled disk image from a tagged commit. It runs only on the owner's Mac.

```bash
git tag v0.1.0
scripts/release.sh
```

It stops unless the working tree is clean and `HEAD` has a `vX.Y.Z` tag. The version comes from the tag and the build number is the larger of `git rev-list --count HEAD` and the committed `CURRENT_PROJECT_VERSION` in `scripts/Version.xcconfig`. The output is `build/Latchkee-X.Y.Z.dmg`, and the script fails unless `spctl` reports it as accepted and notarized.

### One-time setup

1. **Developer ID Application certificate.** In Xcode › Settings › Accounts, select the team, choose Manage Certificates, and add a Developer ID Application certificate. Check it with:
   ```bash
   security find-identity -v -p codesigning
   ```
2. **Provisioning profile "Latchkee Developer ID".** On developer.apple.com, under Certificates, Identifiers & Profiles:
   - Make sure the App ID `io.github.ram-govi.latchkee` exists.
   - Create a profile of type **Developer ID** (macOS) for that App ID and the Developer ID certificate, and name it exactly `Latchkee Developer ID`. It carries `keychain-access-groups`, which Touch ID needs.
   - Download it and double-click it to install.
3. **Team ID.** Create `scripts/Signing.local.xcconfig` from the `.example` file next to it, with your `DEVELOPMENT_TEAM`.
4. **Notary credentials.** Create an app-specific password at account.apple.com, then store it in the keychain under the profile name the script uses:
   ```bash
   xcrun notarytool store-credentials latchkee-notary
   ```

The app inside the disk image isn't stapled on its own, so an app copied out of it needs a network connection the first time it opens, for Gatekeeper's online check.

## License

Latchkee is free software under the [GNU General Public License v3.0](LICENSE). The vendored Argon2 reference code in `Sources/CArgon2/` keeps its own license (CC0 1.0 / Apache 2.0); see `Sources/CArgon2/LICENSE`.
