# Test fixtures

All databases use the master password `test` unless noted. These files are test
data only; never put real secrets here.

## Present

| File | Made with | Contents |
|---|---|---|
| `kdbx31-kxc-aeskdf.kdbx` | `keepassxc-cli` 2.8.0 `db-create -p` | **KDBX 3.1**, AES-KDF, AES-256. Entries "Example Login" (alice / `S3cret-Pass!`, URL, two-line notes with `& <tags>`) and "Unicode Entry" (bob / `üñíçødé-pässwörd`). Used to test the Decision 11 rejection message. |
| `kxc-argon2d-aes.kdbx` | KeePassXC app (owner, 2026-11-19) | **KDBX 4.0**, AES-256, gzip, Argon2d v0x13 (64 MiB, 80 iterations, 4 lanes; ≈0.84 s release build). Database name "Test", one group, one entry: "google.com" (username `ramprasadg`, URL `google.com`, dummy password). Real KeePassXC default settings; slow to unlock, so use it in few tests. |
| `keyfile-xml.keyx` | `keepassxc-cli db-create --set-key-file` | XML keyfile v2.0 (`<Data Hash=…>`). |
| `keyfile-binary32.key` | `head -c 32 /dev/urandom` | 32 raw bytes (used as is). |
| `keyfile-hex64.key` | 32 random bytes as 64 hex characters | Decoded from hex. |
| `keyfile-arbitrary.bin` | `head -c 100 /dev/urandom` | Any other file (SHA-256 of contents). |

Every fixture is listed in `FixtureCatalog.swift` with its key and expected result;
a fixture that is not here yet is skipped, not failed. When adding one, move its row
to "Present" and record the flags byte of each attachment (bit 0 = protected), read
with `FixtureCatalog.attachmentFlags(_:)`.

`keepassxc-cli` 2.8.0 always creates KDBX 3.1 with AES-KDF and has no option to pick
the format or KDF, so KDBX 4 fixtures must be made in the KeePassXC app.

## Still needed (make by hand, then add a row above)

Use the keyfiles above so `CompositeKeyTests` can cover every keyfile kind.

| File | Client | Settings |
|---|---|---|
| `kxc-argon2d-aes-entries.kdbx` | KeePassXC app | KDBX 4, Argon2d, AES-256, password `test`, decryption time ≈100 ms. The two entries from the KDBX 3.1 fixture, in two groups; edit one entry once so it has History; a protected custom field "Recovery code"; `server.crt` attached to one entry; one file attached to both entries; a file attached and then removed, so that only History refers to it; one custom icon. **Phase 4 step 4 (attachments) cannot start until this file exists.** |
| `kxc-argon2id-chacha20.kdbx` | KeePassXC app | KDBX 4, Argon2id, ChaCha20, password `test`. |
| `kxc-aeskdf-kdbx4.kdbx` | KeePassXC app | KDBX 4 with AES-KDF (choose KDBX 4 format explicitly). |
| `kxc-keyfile-xml.kdbx` | KeePassXC app | KDBX 4, password `test` + `keyfile-xml.keyx`. |
| `kxc-keyfile-binary32-only.kdbx` | KeePassXC app | KDBX 4, **no password**, keyfile `keyfile-binary32.key` only. |
| `kxc-keyfile-hex64.kdbx` | KeePassXC app | KDBX 4, password `test` + `keyfile-hex64.key`. |
| `kxc-keyfile-arbitrary.kdbx` | KeePassXC app | KDBX 4, password `test` + `keyfile-arbitrary.bin`. |
| `kxc-uncompressed.kdbx` | KeePassXC app | KDBX 4 with compression turned off. |
| `kxc-twofish.kdbx` | KeePassXC app | KDBX 4, Twofish cipher (rejection test). |

Made only with other clients; they stay here until the owner has those apps (Question 6):

| File | Client | Settings |
|---|---|---|
| `kp2-aeskdf-aes.kdbx` | KeePass 2.x | Default settings, password `test`. |
| `strongbox-argon2id.kdbx` | Strongbox | KDBX 4 default, password `test`. |
| `keepassium-argon2id-chacha20.kdbx` | KeePassium | KDBX 4 default, password `test`. |

Keep key-derivation cost low (decryption time ≈ 100 ms) so tests stay fast.
