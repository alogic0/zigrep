# Bound output from long matching lines

Actual work exposed a missing CLI feature in installed zigrep 0.3.19: searches
through LLVM IR global initializers can print enormous individual lines. The
ripgrep-compatible `--max-columns N` and `--max-columns-preview` options fail
with `UnknownFlag`, preventing bounded context output. Existing `--only-matching`
with a bounded pattern is a temporary workaround, not a permanent tool switch.

The retained minimal reproducer is under
`local-state/validations/max-columns-20261113/`: `repro.txt`, `before.stdout`,
`before.stderr`, `before.exit`. Run:

```sh
~/bin/zigrep --no-config --max-columns 20 --max-columns-preview match \
  local-state/validations/max-columns-20261113/repro.txt
```

Expected: successful match status with the short line intact and bounded preview
of the long matching line, following rg's established output/exit semantics.
Actual: argument failure (`UnknownFlag`). No private project data is in fixtures.

Implement the feature in the owning CLI/output code, including the ordinary
omit-long-lines behavior without preview. Compare supported relevant modes with
installed rg: line numbers, UTF-8, zero/unlimited, equals syntax, multiple lines,
context and existing output modes. Preserve structured JSON validity and match
counts/exit status. Test growing synthetic lines and bound displayed output;
keep machine-dependent timing out of unit assertions. Do not widen this request
into unrelated CLI compatibility work.

Follow the repository AGENTS.md and pinned Zig version. One implementation agent
owns subsequent edits, tests, version update, commit and installation. Qualify
native Debug and ReleaseFast, build final ReleaseFast, atomically install in
`~/bin`, compare installed bytes, rerun the retained reproducer and record source
revision, build command, checks, version and installed SHA-256. Remove only owned
temporary fixtures/caches when no longer used; preserve the diagnostic record.

## Resolution in 0.3.20

The CLI accepts `-M N`, `--max-columns N`, attached/equals values, and preview
enable/disable flags. Shared text rendering now emits omission notices or
complete-character previews for matching lines, context, inverted selection,
multiline output, only-matching text, and replacements. A zero limit remains
unlimited. Byte limits include original line terminators but exclude prefixes;
only-matching limits apply to the selected match or replacement itself.

Column output counts matches over the original haystack, preserving absolute
anchors and retaining one report per selected line. Replacement previews write
only the retained prefix rather than assembling a second full rendered line.
JSON rendering is separate and retains complete events and matching data.
Count, filename, and quiet modes keep their normal selection and exit behavior.

Eight native regressions cover the feature, including UTF-8, context/max-count,
absolute anchors, JSON contents and counters, and growing synthetic lines from
1 KiB through 1 MiB with fixed bounded output. Zig 0.17.0 Debug and ReleaseFast
checks each pass 25/25 build steps and 462/462 tests. The ReleaseFast candidate
matches ripgrep 15.2.0 byte for byte in 32 text cases and matches stderr/status
in all 34 comparison cases; JSON validity and unchanged matching data/counters
are checked natively. The original 127-byte reproducer now succeeds with the
short line intact and the long line preview matching rg.

Exact command metadata, native logs, before/after captures, source revision,
build and installation records are retained in
`local-state/validations/max-columns-20261113/`. Builds use task-owned local and
global caches. Only those caches and the owned expanded temporary fixture are
eligible for cleanup; the original retained reproducer and diagnostics remain.
