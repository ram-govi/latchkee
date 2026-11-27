# Security Policy

Latchkee holds the keys to people's password databases, so security reports get priority over everything else.

## Reporting a vulnerability

Please **don't open a public issue** for a security problem. Use GitHub's private reporting instead: on the repository's **Security** tab, choose **Report a vulnerability**. Only the maintainer sees the report.

Include what you can: the Latchkee version (Settings or the disk image name), macOS version, steps to reproduce, and what an attacker gains. A test `.kdbx` file is welcome; never send a real database or real secrets.

You'll get an acknowledgement within a week. Once a fix ships, the advisory is published and you're credited unless you ask not to be.

## Supported versions

Only the latest release gets security fixes. Latchkee doesn't update itself, so check the Releases page for new versions.

## Scope

In scope:

- Anything that recovers a database's contents or its master key without the credentials: flaws in the KDBX 4 reader or writer, the KDF, the ciphers, or the HMAC and header checks.
- A crafted `.kdbx` file that crashes Latchkee, corrupts the database on save, or runs code.
- Secrets that leave the process when they shouldn't: the clipboard (not concealed, not cleared, or reaching Universal Clipboard), files on disk, logs, or the Touch ID key in the keychain.
- Touch ID unlock working without a matching fingerprint, or after the enrolled fingerprints changed.
- Auto-lock not locking.

Out of scope:

- An attacker who already runs code as your user or as root, or has a debugger attached to Latchkee. Memory protection is best effort; the known gaps are listed under "Known Limits" in [docs/designs/latchkee.md](docs/designs/latchkee.md).
- Weak master passwords, or a KDF configured with low parameters in another client.
- Builds you signed yourself without the `keychain-access-groups` entitlement. They don't offer Touch ID at all, by design.
- Missing features listed under "What it doesn't do" in the [README](README.md).

## How Latchkee protects secrets

- No network access: the app makes no network calls and runs in the App Sandbox.
- Secret values are kept in `SecureBytes`, which wipes them on release, and turn into a `String` only while you choose Reveal.
- Copied passwords are marked concealed and current-Mac-only, and are cleared after 15 seconds, on lock, and on quit.
- The Touch ID key is a hash of the composite key. It's stored in the data protection keychain with `.biometryCurrentSet` and `WhenUnlockedThisDeviceOnly`, so it never syncs and is invalidated when fingerprints change.
- Saves are atomic, and an outside change to the file is detected before overwriting it.
