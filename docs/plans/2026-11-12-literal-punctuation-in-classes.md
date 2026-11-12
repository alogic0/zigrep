# Accept literal punctuation inside character classes

While inventorying `z_llvm/local-state`, an ordinary path extraction expression
failed in zigrep 0.3.13. The smaller cases below reproduce the problem in both
the installed ReleaseFast binary and the source ReleaseSafe binary.

```sh
printf '.\n' | zigrep --no-config -o '[.]'
printf '+\n' | zigrep --no-config -o '[+]'
printf '?\n' | zigrep --no-config -o '[?]'
printf '*\n' | zigrep --no-config -o '[*]'
```

Each command currently prints `error: UnexpectedToken` to stderr and exits 2.
Each should print its literal input character and exit 0. ripgrep 15.2.0 accepts
these cases. Escaping the dot as `[\.]` works in zigrep.

The practical expression is:

```text
local-state/(validations|artifacts|caches|worktrees)/[A-Za-z0-9_./-]+
```

Changing the class to `[A-Za-z0-9_\./-]+` works around the failure. This is a
literal-punctuation issue, not a request for PCRE-only syntax.

Required behavior:

- Accept ordinary literal class members such as `.`, `+`, `?`, and `*` without
  requiring escapes that their bracket context makes unnecessary.
- Check the related punctuation cases against ripgrep, preserving documented
  handling of negation, closing brackets, hyphens, and class-set operators.
- Add native parser/engine and subprocess regressions, including the complete
  path expression, escaped forms, and negated classes.
- Follow the regex dependency's ownership/provenance rules if the bug is in the
  shared provider; do not silently edit a vendored snapshot.
- Run the normal checks and verify the fixed installed configuration with
  `--release=fast`. Update the appropriate patch version and commit the fix.
  Do not push. Report the qualified commit before changing `~/bin`.

The parent task continues its read-only inventory using the escaped expression.
No compiler artifacts or retained evidence should be changed by this fix.

Implemented in zigrep 0.3.14 using the unchanged zig-regex 0.2.2 distribution,
provider commit `f7e8d58bbe79e4eed61a83df2a55b4d23d2add59`. The CLI adds native
subprocess coverage for plain, escaped, negated and set-operation classes,
including the complete path expression. All 286 checks pass in Debug and
ReleaseFast. The provider archive also passes its independent Debug and
ReleaseSafe consumer checks. The output-scaling request remains a separate fix.
