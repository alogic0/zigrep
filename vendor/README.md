# Shared regex source

`zig-regex-0.2.2.tar.gz` is the unmodified source distribution from the
independent `zig-regex` repository, commit
`f7e8d58bbe79e4eed61a83df2a55b4d23d2add59`. Its manifest exports the `regex`
module and requires Zig 0.17.0.

- Archive SHA-256: `8d96a48a32c4c56ff33099def969ca49f802fa82b3d126c8f0adc5dbe739d818`
- Zig package hash: `regex-0.2.2-ez7ct0FSDwCNvWaj580YaE_LZSx_13tNGbN1D5yrGCyz`

The archive includes its MIT license, Unicode license, provenance, design notes,
tests and distribution instructions. Matching fixes belong in that repository;
update the archive, hash and this receipt together after provider and CLI checks.
This release fixes literal punctuation and leading closing brackets in classes.
The `file:` URL is relative to this package and works without a public remote.
Use an archive filesystem path for a direct `zig fetch` command; the relative
`file:` URL is resolved by the consumer build. The source distribution and
independent archive consumer are checked on Zig 0.17.0 in Debug and ReleaseSafe,
including native and Wasm execution. The actual CLI is checked separately in
Debug and ReleaseFast. Provider history remains independent from the
application's releases.
