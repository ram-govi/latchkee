# Contributing to Latchkee

Thanks for your interest. Latchkee is a small, deliberately narrow KeePass client, so please read this before starting on a change.

## Before you write code

- **Bug fixes** are welcome directly as pull requests.
- **New features**: open an issue first. Many requests (browser integration, sync, KDBX 3.1, Twofish) are out of scope on purpose; see "What it doesn't do" in the [README](README.md). Each feature is more code that handles secrets and has to be audited.
- **Security problems**: don't open an issue or pull request. Follow [SECURITY.md](SECURITY.md).

## Building

See "Building and testing" in the [README](README.md). In short:

```bash
swift build
swift test
```

To run the app with Touch ID from Xcode, create `scripts/Signing.local.xcconfig` from the `.example` file with your own team ID. Without the keychain entitlement, Latchkee runs fine but doesn't offer Touch ID.

Building in Xcode bumps `CURRENT_PROJECT_VERSION` in `scripts/Version.xcconfig`. Leave that change out of your pull request.

## Pull requests

- Run `scripts/ci-local.sh` before pushing. It runs what CI runs: a clean build that fails on warnings, all tests including mutation fuzzing, the coverage gates, and the app build.
- If you change `project.yml`, run `xcodegen generate` and commit the regenerated project.
- Add tests for any change to `LatchkeeCore` or `LatchkeeSecurity`. The coverage gates will fail otherwise.
- Never commit a real database, key file, or password. Test fixtures go in `Tests/LatchkeeCoreTests/Fixtures/` with a row in its README.
- Keep secrets out of `String` where the code already uses `SecureBytes`, and don't log them.

## License

By contributing, you agree that your contributions are licensed under the [GNU General Public License v3.0](LICENSE).
