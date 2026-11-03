# Shared regex source

`zig-regex-65e304effed8e58e5ca09a39104f8c24e28fc312.tar.gz` is the unmodified
0.2.0 source distribution from the independent `zig-regex` repository, commit
`65e304effed8e58e5ca09a39104f8c24e28fc312`. Its manifest exports the `regex`
module, qualified on Zig 0.15.2 and 0.17.0.

- Archive SHA-256: `fd72d4e3d2198a197b70e7b996dc97eacb9c4e7e2d30e1459533d558bb67c141`
- Zig package hash: `regex-0.2.0-ez7ct8y7DgDqflioZeuO-GIXrcWzCcZaEHg4toprit2r`

The archive includes its MIT license, Unicode license, provenance, design notes,
tests and distribution instructions. Matching fixes belong in that repository;
update the archive, hash and this receipt together after provider and CLI checks.
The `file:` URL is relative to this package and works without a public remote.
Use an archive filesystem path for a direct `zig fetch` command; the relative
`file:` URL is resolved by the consumer build. The actual CLI passes with empty
local and global caches. This snapshot changes installation documentation only
from the first 0.2.0 candidate; matching source is identical.
