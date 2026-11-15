# Supported Syntax and Non-Goals

This document describes the regex and CLI surface that `zigrep` implements
today. It is intentionally narrower than PCRE2 and other backtracking engines.

## Regex Syntax

The current engine supports:

- Literals, including UTF-8 literals
- Concatenation
- Alternation with `|`
- Capturing groups with `(...)`
- Named capturing groups with `(?P<name>...)`
- Wildcard `.` matching any character except newline
- Anchors `^` and `$`
- Quantifiers `*`, `+`, `?`
- Counted repetition with `{m}`, `{m,}`, and `{m,n}`
- Lazy quantifiers `*?`, `+?`, `??`, and `{m}`, `{m,}`, `{m,n}` followed by `?`
- Character classes like `[abc]`, `[a-z]`, and negated classes like `[^a-z]`
- Shorthand classes `\d`, `\D`, `\w`, `\W`, `\s`, and `\S`
- Word boundaries `\b` and `\B`
- Half-word boundaries `\b{start-half}` and `\b{end-half}`
- Non-capturing groups `(?:...)`
- Inline Unicode mode groups `(?-u:...)` and `(?u:...)`
- Inline local case-fold groups `(?i:...)` and `(?-i:...)`
- Inline scoped multiline and dotall groups `(?m:...)`, `(?-m:...)`, `(?s:...)`, and `(?-s:...)`
- Unscoped inline toggles and bundles like `(?i)`, `(?-i)`, `(?u)`, `(?-u)`, `(?m)`, `(?-m)`, `(?s)`, `(?-s)`, `(?i-u)`, and `(?im)`
- Escaped metacharacters such as `\.`, `\(`, `\)`, `\[`, `\]`, `\{`, `\}`, `\|`, `\*`, `\+`, `\?`, `\^`, `\$`, and `\\`

Notes:

- `.` does not match `\n` by default.
- Matching is UTF-8 aware but stays byte-oriented in the hot path.
- Match iteration suppresses an empty match immediately touching the previous
  match. Other zero-width matches remain visible, including at the end of an
  unterminated line. Ordinary line output does not invent a line after a final
  newline or in empty input. Empty-match advancement skips a complete UTF-8
  scalar, or one invalid byte; explicit multiline iteration retains whole-buffer
  boundary semantics.
- Capture names currently use ASCII letters, digits, and `_`.
- Captures are supported by the engine, but the current CLI still reports whole-line matches rather than named-capture-specific output.
- Inline flags outside the native-core `i/u/m/s` subset are not on the current
  roadmap.
- In particular, CRLF-specific inline forms like `(?R:...)` are future
  consideration only and would require a dedicated line-terminator model.

## Character Class Behavior

Character classes support:

- Literal members: `[abc]`
- Ranges: `[a-zA-Z0-9]`
- Negation in the leading position: `[^0-9]`
- POSIX ASCII classes inside brackets: `[:alnum:]`, `[:alpha:]`, `[:ascii:]`,
  `[:blank:]`, `[:cntrl:]`, `[:digit:]`, `[:graph:]`, `[:lower:]`, `[:print:]`,
  `[:punct:]`, `[:space:]`, `[:upper:]`, `[:word:]`, and `[:xdigit:]`.
  Examples include `[[:digit:]]` and `[^"[:space:]]`. Named negated forms
  such as `[:^space:]` are not implemented; use `[^[:space:]]` instead.
- Literal `]`, `-`, and `^` when used in non-special positions or escaped
- Class-set operators inside bracket classes:
  - subtraction like `[\w--\p{ASCII}]`
  - intersection like `[\p{Greek}&&\p{Uppercase}]`
  - nested forms like `[\w--[\p{ASCII}&&[^_]]]`

Current class-set boundary:

- nested class-set expressions are supported through nested bracketed operands
- each class-set node still uses one explicit operator (`--` or `&&`)
- class-set patterns stay off the raw-byte planner and run on the general VM path

The current engine exposes a growing native Unicode property surface.

Unicode data note:

- the planned Unicode property work borrows checked-in Unicode database files
  from the local `zg` repository at generation time only
- `zigrep` runtime code is expected to use only generated files checked into
  this repo, not a runtime dependency on `zg`
- the current generated Unicode property tables are pinned to Unicode version
  `16.0.0`

Current escape boundary:

- supported control and byte escapes include `\n`, `\r`, `\t`, `\f`, `\v`, `\0`, and `\xNN`
- Unicode literal escapes with braced hex syntax are supported via `\u{...}`
- escaped metacharacters like `\.`, `\(`, `\)`, `\[`, and `\\` are supported
- shorthand classes `\d`, `\D`, `\w`, `\W`, `\s`, and `\S` are supported
  - by default, `\d` and `\D` use Unicode decimal-digit semantics
  - by default, `\w` and `\W` use the Unicode word-character predicate
  - by default, `\s` and `\S` use Unicode whitespace semantics
  - in normal non-multiline search, `\s` does not match `\n`
- word boundaries `\b` and `\B` are supported
  - boundary checks use the same Unicode word-character predicate as `\w`
  - invalid bytes on the raw-byte path are treated as non-word units
- half-word boundaries are supported:
  - `\b{start-half}` checks only the left side for non-word/start-of-input
  - `\b{end-half}` checks only the right side for non-word/end-of-input
  - they use the same Unicode or ASCII word predicate as the surrounding mode
- inline Unicode mode groups are supported:
  - `(?-u:...)` switches shorthand and boundary operators inside the group to ASCII behavior
  - `(?u:...)` switches them back to Unicode-aware behavior inside a nested group
  - inside `(?-u:...)`, Unicode property escapes like `\p{Greek}` remain unsupported
- unscoped inline Unicode toggles are supported:
  - `(?-u)` switches shorthand and boundary operators to ASCII behavior for the
    remainder of the current enclosing group or pattern
  - `(?u)` switches them back to Unicode-aware behavior for the same scope
  - supported bundles may combine `u` with `i`, `m`, and `s`, for example
    `(?i-u)`
  - inside `(?-u)` mode, Unicode property escapes like `\p{Greek}` remain unsupported
- inline local case-fold groups are supported:
  - `(?i:...)` enables local case-insensitive matching for the group
  - `(?-i:...)` disables local case-insensitive matching for the group
  - they compose with global `--ignore-case` and `--smart-case` by overriding
    only the local subgroup
- unscoped inline case-fold toggles are supported:
  - `(?i)` enables case-insensitive matching for the remainder of the current
    enclosing group or pattern
  - `(?-i)` disables case-insensitive matching for the same scope
  - supported bundles may combine `i` with `u`, `m`, and `s`, for example
    `(?im)` and `(?i-u)`
- inline scoped multiline and dotall groups are supported:
  - `(?m:...)` makes `^` and `$` use line-boundary semantics inside the group
  - `(?-m:...)` restores absolute start/end semantics inside the group
  - `(?s:...)` makes `.` match `\n` inside the group
  - `(?-s:...)` keeps `.` from matching `\n` inside the group
  - supported bundles may combine the current native-core subset inside a
    scoped group, for example `(?im:...)`, `(?i-m:...)`, and `(?is:...)`
  - they do not change the CLI-level `-U` / `--multiline` requirement for any
    pattern that can actually match across newlines
- unscoped inline multiline and dotall toggles are supported:
  - `(?m)` makes later `^` and `$` use line-boundary semantics for the
    remainder of the current enclosing group or pattern
  - `(?-m)` restores absolute start/end semantics for the same scope
  - `(?s)` makes later `.` atoms match `\n` for the same scope
  - `(?-s)` keeps later `.` atoms from matching `\n` for the same scope
  - they still do not bypass the CLI-level `-U` / `--multiline` requirement
    for any pattern that can match across newlines
  - supported bundles may combine `m` and `s` with `i` and `u` for the same
    scope, while unsupported flags still fail explicitly
- explicit ASCII regexes such as `[0-9]` and `[A-Za-z0-9_]` remain the stable
  way to request ASCII-only behavior outside inline mode groups
- explicit ASCII whitespace classes such as `[ \t\r\n\f\v]` remain the stable
  way to request ASCII-only whitespace behavior outside inline mode groups
- Unicode property escapes are supported for:
  - `\p{Any}` and `\P{Any}`
  - `\p{ASCII}` and `\P{ASCII}`
  - `\p{Alphabetic}` and `\P{Alphabetic}`
  - `\p{Cased}` and `\P{Cased}`
  - `\p{Case_Ignorable}` and `\P{Case_Ignorable}`
  - `\p{ID_Start}` and `\P{ID_Start}`
  - `\p{ID_Continue}` and `\P{ID_Continue}`
  - `\p{Letter}` and `\P{Letter}`
  - `\p{Lowercase}` and `\P{Lowercase}`
  - `\p{Titlecase_Letter}` and `\P{Titlecase_Letter}`
  - `\p{Modifier_Letter}` and `\P{Modifier_Letter}`
  - `\p{Other_Letter}` and `\P{Other_Letter}`
  - `\p{Mark}` and `\P{Mark}`
  - `\p{Nonspacing_Mark}`, `\p{Spacing_Mark}`, and `\p{Enclosing_Mark}`
  - `\p{Number}` and `\P{Number}`
  - `\p{Decimal_Number}`, `\p{Letter_Number}`, and `\p{Other_Number}`
  - `\p{Punctuation}` and `\P{Punctuation}`
  - `\p{Connector_Punctuation}`, `\p{Dash_Punctuation}`, `\p{Open_Punctuation}`, `\p{Close_Punctuation}`, `\p{Initial_Punctuation}`, `\p{Final_Punctuation}`, and `\p{Other_Punctuation}`
  - `\p{Separator}` and `\P{Separator}`
  - `\p{Space_Separator}`, `\p{Line_Separator}`, and `\p{Paragraph_Separator}`
  - `\p{Symbol}` and `\P{Symbol}`
  - `\p{Math_Symbol}`, `\p{Currency_Symbol}`, `\p{Modifier_Symbol}`, and `\p{Other_Symbol}`
  - `\p{Other}` and `\P{Other}`
  - `\p{Control}`, `\p{Format}`, `\p{Surrogate}`, `\p{Private_Use}`, and `\p{Unassigned}`
  - `\p{Uppercase}` and `\P{Uppercase}`
  - `\p{Whitespace}` and `\P{Whitespace}`
  - `\p{XID_Start}` and `\P{XID_Start}`
  - `\p{XID_Continue}` and `\P{XID_Continue}`
  - `\p{Default_Ignorable_Code_Point}` and `\P{Default_Ignorable_Code_Point}`
  - `\p{Emoji}` and `\P{Emoji}`
  - Script support is also available in these forms:
    - direct names like `\p{Greek}` and `\p{Hebrew}`
    - qualified names like `\p{Script=Greek}`
    - short aliases like `\p{sc=Grek}`
  - `Script_Extensions` support is also available in these forms:
    - qualified names like `\p{Script_Extensions=Greek}`
    - short aliases like `\p{scx=Grek}`
  - script names and `sc=` aliases are generated from the pinned Unicode
    `Scripts.txt` and `PropertyValueAliases.txt` data
  - `Script_Extensions` data is generated from the pinned Unicode
    `ScriptExtensions.txt` data
  - `Unknown` / `Zzzz` follows the script fallback behavior for unassigned,
    private-use, and surrogate code points
  - the same property items may also appear inside bracket classes
    - for example `[\p{Letter}\P{Whitespace}]`
    - this also applies to `Script`, `Any`, and `ASCII` forms
  - accepted aliases currently include:
    - family aliases such as `L`, `N`, `M`, `P`, `S`, `Z`, and `C`
    - subgroup aliases such as `Ll`, `Lu`, `Lt`, `Lm`, `Lo`, `Mn`, `Mc`, `Me`, `Nd`, `Nl`, `No`, `Pc`, `Pd`, `Ps`, `Pe`, `Pi`, `Pf`, `Po`, `Sm`, `Sc`, `Sk`, `So`, `Zs`, `Zl`, `Zp`, `Cc`, `Cf`, `Cs`, `Co`, and `Cn`
    - long-name aliases such as `alpha`, `lower`, `upper`, `punct`, `space`, `white_space`, and `private_use`
  - property names are normalized by ignoring ASCII case, `_`, `-`, and ASCII whitespace
  - `Any` matches any valid Unicode scalar
  - `ASCII` matches only scalars in `U+0000..U+007F`
  - invalid raw bytes do not match positive Unicode properties and do match
    negated Unicode properties
- `\u{...}` accepts 1 to 6 hex digits and rejects surrogate code points and values above `U+10FFFF`

## Explicit Non-Goals

The following syntax is intentionally unsupported and should be treated as out
of scope for the main engine:

- Backreferences
- Lookahead and lookbehind
- Conditional groups and PCRE2 control verbs
- Recursion and subroutine calls
- Features that require general backtracking semantics
- Full PCRE2 compatibility

In particular, `(?:...)`, the `i/u/m/s` scoped and unscoped inline flag forms,
and grouped bundles over that same subset are supported, but other `(?...)`
group forms are rejected explicitly rather than being interpreted partially.

## CLI Behavior

The current CLI supports:

- `zigrep [FLAGS] PATTERN [PATH...]`
- Recursive search from each path; when omitted, searches piped/redirected stdin or defaults to `.` when stdin is a terminal or `/dev/null`
- Hidden-file inclusion with `--hidden`
- Ripgrep-style unrestricted search with `-u`, `-uu`, and `-uuu`
- Ignore controls with `--ignore-file`, `--no-ignore`, `--no-ignore-vcs`, and `--no-ignore-parent`
- Symlink following with `--follow`
- Case-insensitive search with `-i` / `--ignore-case` and `-S` / `--smart-case`
- Literal search with `-F` / `--fixed-strings`
- Whole-line matching with `-x` / `--line-regexp`
- Explicit pattern passing with repeated `-e` / `--regexp`
- Pattern files with repeated `-f` / `--file` (one pattern per line, `-` for stdin)
- Case-sensitive path glob filtering with repeated `-g` / `--glob`
- File type filters with `-t`, `-T`, `--type-add`, and `--type-list`
- Candidate-file listing with `--files`
- Binary-file search controls with `--text` and `--binary`
- Buffered or mmap-backed reads with `--buffered` and `--mmap`
- Worker-count control with `-j` or `--threads`
- Result ordering with `--sort` / `--sortr` for `path`, `modified`, and `accessed`
- Walk depth limiting with `--max-depth`
- Text line length limiting with `-M` / `--max-columns` and `--max-columns-preview`
- Context lines with `-A` / `--after-context`, `-B` / `--before-context`, and `-C` / `--context`
- Matching-line limit with `-m` or `--max-count`
- Count-only output with `-c` or `--count`
- Matching-file output with `-l` or `--files-with-matches`
- Non-matching-file output with `-L` or `--files-without-match`
- Inverted line selection with `-v` or `--invert-match`
- Match-only output with `-o` or `--only-matching`
- Output-only replacement with `-r` or `--replace`
- Newline-delimited JSON output with `--json`
- NUL-delimited path output with `--null` for file-path reporting modes
- Search summary output with `--stats`
- Quiet mode with `-q` / `--quiet`
- Grouped text output with `--heading`
- Output toggles with `-H`/`--with-filename`, `--no-filename`, `-n`/`--line-number`, `--no-line-number`, `--column`, and `--no-column`
- `--` to terminate flag parsing

Options may appear before or after the pattern and paths. Short flags can be
combined (`-ni`) and values attached (`-A42`, `-fpatterns.txt`); long value
options also accept `=` (`--glob=*.zig`). Use `--` before positional arguments
that begin with a dash. Explicit `-e` or `-f` options make all positionals paths,
even when the options appear after them.

`--max-depth N` counts every entry relative to each supplied path, which has
depth 0. A limit of 0 searches or lists only explicitly named files and does
not descend into directory roots. A limit of 1 includes each directory root's
immediate files; 2 also includes files in its immediate subdirectories. The
limit applies to normal search, `--files`, and followed symlinks. Each path in
a multi-root invocation starts its own depth count.

`-M N` or `--max-columns N` replaces text lines exceeding N bytes with an
omission notice. The original line terminator counts toward the limit, while
filename, line-number, and column prefixes do not. `--max-columns-preview`
shows up to N complete UTF-8 characters followed by an omission marker instead;
invalid bytes keep the normal escaped-text handling. Use
`--no-max-columns-preview` to disable previews. A limit of 0 is unlimited, and
preview alone has no effect. Attached values (`-M200`, `--max-columns=200`)
are accepted.

The limit covers matching lines, context, inverted selection, replacements,
and multiline text. With `-o`, it applies to each printed match or replacement
instead of the entire source line. Match selection, counts, path-only modes,
quiet status, and JSON events retain their normal behavior; JSON line data is
never truncated.

Code-search note:

- `-F` or `--fixed-strings` treats the pattern literally instead of as regex syntax
- `-x` or `--line-regexp` requires a match to span an entire line; with `-F`,
  the line must equal one of the literal patterns
- `-e PATTERN` or `--regexp PATTERN` provides the pattern explicitly and is the intended way to search for patterns beginning with `-`
- repeated `-e` flags are allowed and currently compose as one OR-style search
- repeated `-e` also composes with `-F`; each explicit fixed string is escaped independently before search
- `-f` combines with `-e` and `-F`; CRLF and an unterminated final pattern are accepted
- case-sensitive `-F` pattern sets compile directly into a shared literal trie,
  avoiding regex expansion and one compiled copy per parallel worker;
  case-folded searches retain the Unicode regex implementation
- an empty pattern file matches nothing, while a blank pattern line matches
  every input line (only empty lines with `-x`)
- `^` and `$` refer to line boundaries by default; scoped `(?-m:...)` keeps absolute-anchor semantics
- `--files` lists candidate files after traversal, ignore filtering, glob filtering, hidden-file policy, symlink policy, and type filtering
- unsorted file listings stream results during traversal and return `1` when no
  files qualify; a closed output pipe (for example, after `head`) ends quietly

`--line-regexp` note:

- the whole expression is constrained, including every alternative supplied
  through `-e` and `-f`; `-x 'foo|foobar'` matches the complete line `foobar`
- literal paths need no regex escaping with `-Fx`; prefixes and suffixes do
  not count as matches
- the line terminator is LF; a preceding CR is part of the line, so `-x foo`
  does not match `foo\r\n` unless the pattern also includes the CR
- an unterminated final line is eligible; empty input and a final LF do not
  create extra lines in normal line-oriented output
- case folding, captures, replacement, inversion, quiet output, counts,
  context and `--max-count` retain their existing behavior
- with `-U`, matches may span multiple complete lines; they must begin at a
  line start and end at a line end, and use the existing multiline report format
- `-qFx` returns 0 for an exact match, 1 for absence, and 2 for errors;
  callers must distinguish absence from errors

`--files` note:

- `--files` is a path-only mode and does not compile or run a regex matcher
- normal traversal and filtering flags still apply, including `--hidden`, `-u` / `-uu` / `-uuu`, `-g`, `-t`, and `-T`
- `--null` applies to `--files`
- `--stats` is a no-op with `--files`
- match-oriented flags such as explicit patterns, `-F`, `-x`, `-v`, `-l`, `-L`, context flags, JSON output, heading output, and line/column toggles are rejected in `--files` mode

`--replace` note:

- `-r` or `--replace` changes printed match output only and does not rewrite files
- replacement expansion supports `$0`, numbered captures like `$1`, braced forms like `${1}`, named captures like `$name` or `${name}`, and `$$` for a literal `$`
- unknown capture names or indexes expand to an empty string
- replacement currently remains incompatible with non-text or non-line-oriented modes such as `--count`, `--json`, `-v`, and multiline search

Filename default note:

- when searching one explicit file path, text line output and `--only-matching` suppress filename, line-number, and column prefixes by default
- `--count` already prints only the count value in that case
- `-H` or `--with-filename` restores the filename prefix explicitly
- `-n` or `--line-number` restores line numbers explicitly
- `--column` restores columns explicitly and also implies line numbers
- `--no-filename` still suppresses it explicitly
- directory searches, multiple explicit paths, `--heading`, and stdin labeling keep their own existing behavior

`--sort` note:

- `--sort path` and `--sortr path` sort results by path in ascending or descending order
- `--sort modified` and `--sortr modified` sort results by file modification time
- `--sort accessed` and `--sortr accessed` sort results by file access time
- timestamp sorts use path order as a deterministic tie-breaker
- when no explicit sort is requested, default file/path ordering remains implementation-defined
- `--sort` / `--sortr` are the stable ordering surface when reproducible output order matters
- sorting stays in the collected result-ordering layer and forces single-threaded reporting
- `created` is recognized as a sort mode but is currently rejected with an explicit creation-time-unavailable message on the current portable implementation surface

`--quiet` note:

- `-q` or `--quiet` suppresses normal stdout output
- in normal search mode, exit code `0` still means at least one match and `1` means no matches
- in `--files` mode, exit code `0` means at least one candidate file would be searched and `1` means none would be searched
- `--files --quiet` stops after the first candidate file that survives filtering

`--max-count` note:

- `-m N` or `--max-count N` selects at most `N` matching lines per file
- Additional matches inside the final after-context window retain match
  separators, columns, replacement captures, and statistics, but do not extend
  that window
- without context, that limits printed matching lines
- with `--count`, that limits the counted matching lines too
- with `--only-matching`, `zigrep` still prints every match occurrence from the first `N` matching lines

`--invert-match` note:

- `-v` or `--invert-match` selects non-matching lines instead of matching lines
- with normal output, it prints the lines that do not match the pattern
- with `--count`, it counts non-matching lines
- with `--files-with-matches` and `--files-without-match`, it uses the inverted line-selection semantics
- `--invert-match` is currently rejected with `--only-matching` and with context output

Context mode note:

- `-A N` prints `N` trailing context lines after each matching line
- `-B N` prints `N` leading context lines before each matching line
- `-C N` prints both leading and trailing context lines
- overlapping context groups are merged, and disjoint groups are separated by `--`
- context mode is currently supported only for normal line output
- combinations with `--count`, `--files-with-matches`, `--files-without-match`, or `--only-matching` are rejected
- context mode is also rejected with `--json` in the current implementation

`--json` note:

- `--json` emits newline-delimited JSON events only for normal line-report modes
- line and only-matching output emit `begin`, `match`, `end`, and final `summary` events
- `--count`, `--files-with-matches`, and `--files-without-match` currently fall back to normal text output, matching ripgrep more closely than the earlier custom JSON events
- line-mode `match` events include nested `path.text`, `lines.text`, `line_number`, `absolute_offset`, and `submatches`
- in line-mode JSON, `lines.text` keeps the full matched line payload, and `--only-matching` narrows the reported match through `submatches` instead of replacing the line payload
- line-mode `end` and `summary` events include elapsed timing metadata with `secs`, `nanos`, and `human` fields
- displayed JSON text content uses the same escaping rules as text output, including `\xNN` escapes for invalid or unsafe bytes
- this is still smaller than ripgrep's full JSON schema, mainly in longer-tail metadata and exact field coverage

`--null` note:

- `--null` currently applies to `--files`, `--files-with-matches`, and `--files-without-match`
- those modes emit file paths terminated with `\0` instead of `\n`
- `--null` is currently rejected with normal line output, count output, context output, and `--json`

`--stats` note:

- `--stats` prints a ripgrep-like multi-line search summary to stderr after the normal search output
- the current summary includes match count, matched-line count, matched-file count, searched-file count, printed/search byte counts, and elapsed searching/total time
- skipped binary files and emitted warnings are reported as extra trailing lines when those counters are non-zero
- `--stats` does not change normal exit codes or stdout search results
- `--stats` is currently a no-op with `--files`, `--files-with-matches`, and `--files-without-match`

`--heading` note:

- `--heading` groups text line output by file
- each matching file is printed once as a heading, followed by its matching lines without the filename prefix
- groups are separated by a blank line
- `--heading` is currently supported only for text line output, including context mode
- `--heading` is rejected with count output, file-path-only output, `--json`, and `--null`

Multiline status note:

- `-U` / `--multiline` enables searches that can span line terminators
- `--multiline-dotall` makes `.` match `\n` in multiline mode
- the pinned target semantics for implementation are:
  - multiline mode permits matches to span line terminators
  - `.` still does not match `\n` by default
  - `--multiline-dotall` makes `.` match `\n`
  - multiline reporting will stay line-oriented by projecting full match spans back to covered display lines
- the current text output prints one merged display block per multiline match group, with line and column prefixes anchored to the first matched line
- `--only-matching` in multiline mode prints the exact matched substring, even across lines, with prefixes anchored to the first matched line
- `--count` in multiline mode counts multiline matches, not lines
- context mode in multiline mode expands around merged display blocks instead of individual internal match lines
- `--json` in multiline mode emits one `match` event per raw multiline match
  - `line_number` and `column_number` stay anchored to the first matched line
  - `match_span` stays the raw exact match span
  - `line_span` is the projected display-block span in normal multiline line mode and the raw exact match span in multiline `--only-matching`
- `--heading`, `--stats`, `--files-with-matches`, and `--files-without-match` are supported in multiline mode
- unsupported multiline combinations are still rejected for now:
  - `-v` / `--invert-match`
  - `-m` / `--max-count`

For non-technical users:

- `--buffered` means "use the simpler, safer read method for every file"
- `--mmap` means "use the faster read method when possible"

Practical guidance:

- use `--buffered` if you want the most conservative behavior
- use `--mmap` if you want normal fast behavior on regular files
- if you are unsure, the default behavior is already reasonable for typical use
- binary-file detection is intentionally normalized across `--buffered` and `--mmap`

`--glob` note:

- `-g GLOB` or `--glob GLOB` filters discovered file paths relative to the
  invocation directory; explicit file arguments bypass traversal filters
- `--iglob GLOB` applies the same filtering but matches ASCII case-insensitively
- repeated `-g` flags are allowed
- repeated `--iglob` flags are allowed
- `-g` and `--iglob` can be mixed, and each glob keeps its own case-sensitivity
- a plain glob like `*.zig` includes matching paths
- a bang-prefixed glob like `!main.zig` excludes matching paths
- if any positive globs are present, `zigrep` treats them as an allow-list
- patterns without `/` match basenames, not arbitrary parent directory names
- `*` and `?` do not cross `/`; `**/` matches zero or more directory levels;
  backslash escapes a literal glob character
- later matching rules take precedence, and excluded directories are pruned
- a positive glob can include a hidden or ignored file, but cannot reach into a
  parent directory that has already been excluded

File type note:

- `-t TYPE` includes only files matching the named file type
- `-T TYPE` excludes files matching the named file type
- `--type-add name:glob[,glob...]` adds or extends a file type definition at runtime
- `--type-list` prints the current built-in and runtime-added file type definitions and exits
- type filtering is applied to file paths relative to each searched root
- `zigrep` currently ships a small built-in type table; it is not yet ripgrep's full file type catalog

Ignore-control note:

- by default, `zigrep` applies the current small internal `.gitignore`-subset matcher
- it loads `.gitignore` from the searched root and, unless disabled, parent directories up to the enclosing Git repository or worktree boundary (`.git/` directory or `.git` pointer file)
- at a Git repository or worktree boundary, `zigrep` also loads `info/exclude` from the resolved common Git directory (`commondir` when present inside `gitdir`, or `gitdir` / `.git` otherwise) before that root's `.gitignore`
- directory-only rules prune matching child directories; an explicitly supplied
  search root remains searchable even when an ancestor rule excludes it
- nested `.gitignore` discovery and the full gitignore grammar remain unsupported
- `--ignore-file PATH` adds extra ignore rules from `PATH`
- `--no-ignore` disables all ignore filtering
- `--no-ignore-vcs` disables VCS ignore loading (`.gitignore` and `info/exclude`) but still allows explicit `--ignore-file` rules
- `--no-ignore-parent` keeps the searched root's own VCS ignores but skips parent directories
- `-u` is a shortcut for disabling ignore filtering
- `-uu` disables ignore filtering and includes hidden files
- `-uuu` disables ignore filtering, includes hidden files, and searches binary files

Case-mode note:

- `-i` or `--ignore-case` enables case-insensitive search
- `-S` or `--smart-case` enables ignore-case unless the pattern contains uppercase letters
- when both are present, the last one wins
- case-insensitive matching works through a folded regex rewrite instead of a separate VM mode
- the current rewrite uses generated simple case-fold data for Unicode literal and
  class folding, including cases like Greek sigma and accented Latin literals
- under `-i`, case-related Unicode properties such as `Lowercase`,
  `Uppercase`, and `Titlecase_Letter` are folded through the same simple
  case-fold closure in both top-level `\p{...}` atoms and bracket classes
- smart-case uppercase detection is Unicode-aware and currently treats
  `Uppercase` code points as case-sensitive triggers
- titlecase characters do not force smart-case sensitivity; they stay on the
  ignore-case path, matching the current observed ripgrep behavior
- case-folded patterns currently stay off the raw-byte planner and use the
  general VM path
- broad Unicode case-insensitive class ranges now use a dedicated folded-range
  representation instead of expanding every code point into literal class
  members
- examples such as `[\u{0000}-\u{FFFF}]` under `-i` are now accepted and stay
  on the general VM path instead of the raw-byte planner

Current `--text` note:

- `--text` disables binary-file skipping and tries to search the file anyway
- if a file contains invalid UTF-8 bytes, the current implementation uses raw-byte matching against the original file bytes instead of retrying through a lossy shadow buffer
- planner-friendly literal, grouping, and simple byte-sequence regexes use the planner fast path, and remaining supported shapes fall through to the general raw-byte VM path
- planner-friendly empty capture groups like `a()b` are covered by that raw-byte path too
- default mode now uses that same raw-byte matcher for text-like invalid UTF-8 files; `--text` mainly changes file-selection policy by disabling binary-file skipping
- literal-only UTF-8 classes like `[ж]`, negated literal-only UTF-8 classes like `[^ж]`, small positive UTF-8 ranges like `[а-я]`, negated small UTF-8 ranges like `[^а-я]`, larger Unicode ranges like `[Ā-ӿ]`, `[^Ā-ӿ]`, or `[Ā-ӿ]+`, bare anchors like `^` or `$`, grouped alternation branches that use those anchored forms, and anchored grouped patterns like `(^ab)+c` are covered by that planner too while keeping normal anchor semantics; the remaining misses are broader regex shapes that still fall outside the planner
- when `--text` is active on binary-containing input, text output now prints the matched line bytes raw, including NUL bytes, instead of escaping them as `\xNN`
- normal non-`--text` text output and JSON output keep their existing escaping rules
- the exact current rules are documented in [docs/invalid-utf8-semantics.md](invalid-utf8-semantics.md)

Encoding note:

- `-E auto` is the default and allows BOM-based UTF-16 decoding
- `-E utf8`, `-E latin1`, `-E utf16le`, and `-E utf16be` force those decode paths
- `-E none` treats input as raw bytes and bypasses decode/transcode handling
- explicit non-`auto` encodings also bypass the default binary-file skip check tied to auto-detection

Compressed-input note:

- `-z` and `--search-zip` enable gzip-compressed file search
- this currently searches single gzip-compressed file payloads, not archive members
- compressed bytes are decompressed before binary detection, encoding handling, and match reporting
- this is an initial compressed-stream step, not full ripgrep-compatible compressed-input coverage

Preprocessor note:

- `--pre CMD` runs `CMD <path>` and searches the command's stdout instead of the file's original bytes
- `--pre-glob GLOB` limits that transform to matching paths; without `--pre-glob`, `--pre` applies to every searched file
- `--pre` uses simple whitespace splitting for the command string, not shell parsing or quoting
- when both `--pre` and `-z` are present, `--pre` takes precedence for files selected by `--pre-glob`

Config note:

- `--config-path PATH` loads default flags from `PATH`
- `ZIGREP_CONFIG_PATH` provides the same behavior through the environment when `--config-path` is not given
- `--no-config` disables config loading for a single run
- config files are line-oriented: each non-empty, non-comment line becomes one extra CLI argument
- config arguments are prepended before command-line arguments, so later CLI flags still override config defaults

Status and warning note:

- exit code `0` means at least one match was found
- exit code `1` means no matches were found
- exit code `2` means a CLI or runtime error occurred; a missing input path is
  diagnosed while the remaining explicit paths are still searched
- non-fatal file and directory skips remain warnings on stderr and do not change the grep-style `0` or `1` result
- `--stats` now includes `warnings_emitted` alongside the existing search counters
- compressed-input and preprocessor skips use readable warning text instead of raw internal error names

`--binary` note:

- `--binary` searches binary files but suppresses matching line content
- in normal text output, a matching binary file prints `binary file matches (found "\0" byte around offset N)`
- with `--files-with-matches` and `--files-without-match`, it uses file-selection semantics over binary files
- `--binary` is currently rejected with `--count`, `--only-matching`, `--heading`, and `--json`

Sort note:

- `--sort path` sorts results by path in ascending order
- `--sortr path` sorts results by path in descending order
- `--sort none` and `--sortr none` disable sorting again
- sorting is applied after filtering and before reporting
- sorting currently supports path order only; timestamp-based sort modes are not implemented yet
- sorting forces single-threaded reporting so output order stays stable
- sorting applies to normal search output, `--files`, `--files-with-matches`, `--files-without-match`, `--count`, and `--json`
- `--quiet` observes the sorted candidate order when sorting is enabled

Replace note:

- `-r TEXT` or `--replace TEXT` rewrites each matched span in printed text output to `TEXT`
- replacement is currently output-only; it does not rewrite files on disk
- replacement currently uses the replacement text literally
- capture expansion such as `$1` or named-group replacement is not implemented yet
- replacement works with normal text line output, `--only-matching`, `--heading`, context output, stdin search, and path sorting
- replacement is rejected with `--count`, `--files-with-matches`, `--files-without-match`, `--json`, `-v` / `--invert-match`, multiline search, and binary-suppressed output

Stdin note:

- when no explicit path is given, `zigrep` searches piped or redirected stdin and falls back to `.` when stdin is a terminal or `/dev/null`
- positional `-` explicitly forces stdin (including when `/dev/null` is attached or when mixed with file paths);
  `./-` addresses a literal file named `-`
- stdin is buffered once before searching; mixed inputs produce output in
  operand order, and only the first `-` operand is searched
- normal line output, `--count`, and `--only-matching` omit the filename prefix
  by default for stdin alone; mixed or repeated explicit operands enable the
  usual filename prefixes unless `--no-filename` is supplied
- path-oriented stdin output uses the label `stdin`
- `--files-with-matches`, `--files-without-match`, and `--null` use `stdin`;
  JSON preserves its existing `<stdin>` path label and mixed inputs emit one
  combined summary after all per-input events
- `--files` traverses paths regardless of redirected stdin and does not read that stream
- `-f -` consumes stdin as patterns; without explicit search paths it then searches `.`
- when combined with positional `-`, `-f -` leaves an empty search input;
  pattern bytes are never searched again as content
- explicit file-only searches, file listing, and help/version output do not wait for unrelated stdin
- stdin uses the same existing report-mode restrictions as implicit piped input,
  including path-only `--null` output and no `--pre` processing

Output is line-oriented. When enabled, prefixes are emitted in this order:

- file path
- line number
- column number

## Search-Tool Non-Goals

The current search tool does not yet implement:

- `.gitignore` compatibility beyond the small internal ignore-rule subset
- timestamp-based sorting controls
- capture-expanding replacement and file-rewriting substitution
- full ripgrep flag compatibility

## Performance Model

The engine is designed around predictable automata-friendly execution:

- literal prefilters before full matching
- lazy DFA for non-capturing search
- Pike VM for captures and general correctness
- ASCII-first fast paths
- optional SIMD-gated literal scanning

This is why the supported syntax is intentionally smaller than backtracking
regex engines.
