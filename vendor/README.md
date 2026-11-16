# Shared regex source

`zig-regex-0.2.3.tar.gz` is the unmodified source distribution from the
independent `zig-regex` repository, commit
`9d9671fc497190b1097a3f7cc8937aa6bf8fc6f8`. Its manifest exports the `regex`
module and requires Zig 0.17.0.

- Archive SHA-256: `5cd0267e5ef662a9624b8f9a04fe1052e1c25324155c8273e4f117fc148324b8`
- Zig package hash: `regex-0.2.3-ez7ct3FpDwBHIOqsEUU74_G67V8_BdmsypSHTvOxpTVv`

The archive includes its MIT license, Unicode license, provenance, design notes,
tests and distribution instructions. Matching fixes belong in that repository;
update the archive, hash and this receipt together after provider and CLI checks.
This release replaces repeated word-boundary prefix scans with bounded local
UTF-8 context lookup, preserving Unicode, ASCII-only and malformed-byte
classification, byte offsets and captures. Literal punctuation fixes from
0.2.2 remain included.
The `file:` URL is relative to this package and works without a public remote.
Use an archive filesystem path for a direct `zig fetch` command; the relative
`file:` URL is resolved by the consumer build. The source distribution and
independent archive consumer are checked on Zig 0.17.0 in Debug and ReleaseSafe,
including native and Wasm execution. The actual CLI is checked separately in
Debug and ReleaseFast. Provider history remains independent from the
application's releases.
