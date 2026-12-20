# Nu 0.118 migration and review reference

Use this guide for **0.118.0**. Keep new syntax in files loaded only by
compatible Nu versions. A runtime `if` cannot hide a parse error from an
older parser. For the previous contracts see [Nu 0.117](nu-0.117-migration.md).

## Start with data loss and changed results

| Review first                         | Risk on upgrade                                                | Check in the [smoke suite](../tests/nu-0.118-smoke.nu)                               |
| ------------------------------------ | -------------------------------------------------------------- | ------------------------------------------------------------------------------------ |
| Same-file writes and early consumers | Truncation or partially executed side effects                  | `test-streams` counts reads and checks the file before and after replacement         |
| CSV/TSV, joins and headers           | Lexical sort, incompatible keys or a different column selected | `test-tabular-input` preserves `007` and inspects duplicate names                    |
| Ranges and dates                     | Empty countdowns, broader matches or shifted wall times        | `test-ranges` and `test-dates` exercise bounds and a 23-hour day                     |
| Errors in discarded rows             | A pipeline now fails or exits before later work                | `test-errors` drains failing inputs and checks process status                        |
| Shell boundaries                     | Changed argv, environment, prompt and wrapper behavior         | `test-environment` and `test-cli` check case, conversions, overlays and child output |
| Examples and definitions             | Earlier parse failures or unexpected execution                 | `test-patterns-and-parser` and `test-examples` separate parsing from execution       |

## Streaming input and errors

A single use at the head of a pipeline can pass the stream through, even
after setup. Statements before the first use receive no implicit input.
A setup step like `let n = length` can now give zero. Reads in an earlier
nested `if` body can also see empty input. Bind explicitly for multiple passes.

See [the typed preview and summary commands](advanced-patterns.md#single-pass-input-on-nu-0118)
for both patterns.

Repeated references, value access such as `$in.0` and `let rows = $in`
collect input. A streamed external retains its final newline and process
status. In `^cmd | do { $in | complete }` the result can omit `stderr`
when that stream was never captured. Inspect optional fields accordingly.

**Finish reading before overwriting.** `drop N` now buffers the last N
rows of list/table input. Neither it nor a single piped `$in` guarantees
that a file is fully read before `save -f` starts. `open | lines` carries
source metadata that can block a same-file write. An external reader lacks
that protection. For a bounded line transformation, use
`open data.txt | lines | drop 1 | collect | save -f data.txt`. This
reserializes lines. Check newline and encoding requirements.

**Check the external reader's exit status before processing.** On 0.118.0
with default `pipefail=true`, a producer that printed two lines and exited
7 still overwrote the file with the first line through
`lines | drop 1 | collect | save -f` inside `try`. The handler never ran.
For bounded UTF-8 text, capture the result directly and stop on failure.
This example rewrites a plain text file. It passes an absolute path to
`cat` so even a file named `-` is read from disk. Test on a disposable copy.

```nu
def drop-footer [file: path]: nothing -> nothing {
    let target = ($file | path expand --strict)
    let label = {text: 'input file', span: (metadata $file).span}
    if ($target | path type) != file {
        error make {msg: 'Expected a regular file', label: $label}
    }
    let result = (^cat $target | complete)
    if $result.exit_code != 0 {
        error make {msg: $'Reader exited ($result.exit_code)', label: $label}
    }
    $result.stdout | lines --strict | drop 1 | save --raw -f $target
}
```

For large inputs or stronger failure isolation, write a separate file,
verify the producer succeeded and validate the output before replacement.
Collect ordinary `ls` output before mutating other entries in the same
directory. Multiple raw files passed to `open` form one
byte stream, so use `each` over paths to preserve file boundaries.

- `last`, `get`, `skip`, `drop` and other consumers surface errors in items
  they discard. Failing predicates in `take while` and related commands
  propagate. Use optional access for genuinely optional fields.
- Handle row errors before buffering commands. Drain the pipeline inside
  `try` to observe late errors. Early consumers like `first` can stop before
  a failure. `first --strict 1` and `last --strict 1` reject empty input.
- A consumed `exit 7` inside `each` ends the script with code 7. A handled
  failure in `try` without `catch` updates `$env.LAST_EXIT_CODE`, even when
  the Nu process exits zero. Capture external status with `complete` at
  the boundary where it matters. See [stream patterns](advanced-patterns.md).

## Data contracts

```nu
let orders = "sku,qty\n007,10\n008,2" | from csv | into int qty
$orders | join [{sku: '007', name: apple}] sku | get 0.qty  # 10
```

- `open` on CSV/TSV and `from csv`/`from tsv` default to strings.
  Convert numeric measures before sorting or summing. Keep significant
  zeros on both sides of a join. Use `open --raw data.csv | from csv --infer`
  only for intentional inference. `--no-infer` still works with a warning.
  A reader separator, quote, comment or escape must be ASCII.
- Repeated headings gain suffixes that avoid reserved names. The first
  `x` wins, so `x,x,x_1` becomes `x,x_2,x_1`. Inspect generated `columnN`
  names for blanks. `join` uses typed equality. Distinct homogeneous non-null
  key types raise `nu::shell::type_mismatch`, and null differs from `''`.
- Empty `transpose -d` returns `{}`. `rename --column` errors on a missing
  source even if the destination exists. Use `rename --block` for conditional
  renames. Quote `compact 'a.b'` for a literal column, since `compact a.b`
  now follows a nested path. `flatten` keeps a list after an empty record.
- `from xml --namespaces` keeps qualified names and declarations. Plain
  `from xml` still collapses `id` and `r:id`. Prefix preservation alone
  does not resolve names to URIs.
- `to yaml` and `to yml` accept `--non-roundtrip 'lossy'` without
  `--serialize`. The [writer and regression test](https://github.com/nushell/nushell/blob/0.118.0/crates/nu-command/src/formats/to/yaml.rs)
  confirm equivalent behavior. Keep `--serialize` for older targets and
  only opt in if losing type fidelity is acceptable.
- Empty, comment-only and raw-NUL NUON documents fail. Store `null`
  explicitly and serialize strings with `to nuon`. Parse JSON with
  `from json` since JSON control escapes can differ from NUON escapes.

## Patterns, ranges and parsing

```nu
let [{$name, $port = 80, $tag?, ..$extra}] = [{name: web, tls: true}]
# name is web, port is 80, tag is null, extra is {tls: true}
[{n: null} {} {n: 2}] | each {|{$n = 7}| $n }  # [7 7 2]
```

A table is a list of rows. `[{$name}]` requires exactly one row and
`[{$name}, ..]` takes the first. A missing required field gives
`nu::shell::pattern_mismatch` at runtime, or a parse failure in `const`.
Defaults replace explicit null as well as missing values. Check key presence
first when the distinction matters. Patterns also work in `mut`, assignment,
`for` and closure parameters. Keep named `def` parameters and destructure
inside the body.

```nu
1..5 | reverse                     # [5 4 3 2 1]
[a b c d e] | slice 0..2..-1       # [a c e]
2.5 in 1..3                        # true
7 in [...(1..3..9)]                # true
```

- Ranges count up. A lower end yields zero iterations and a descending
  step errors. Negative slice bounds count from the back. Ordinary `1..-1`
  is empty. Slices honor steps. Check stored NUON for old descending steps.
- `in` and `match` check interval bounds and reject nondefault steps.
  `2.5 in 1..2..3` is true because the second value gives the default
  step of one. `4 in 1..3..9` errors at runtime. The same nondefault
  step in a literal `match` pattern fails to parse.
  Use a finite spread for discrete membership or a `list<int>` argument.
  `..0` starts at zero. Use a guard for all nonpositive numbers.
- Cell-path inference is on by default. Parse-check assignments, optional
  members and declared `if`/`match` outputs. The release notes describe
  stronger branch checks. A tested `int` command with **two string arms**
  failed to parse, but `def f [b: bool]: nothing -> int { if $b { 1 } else { "x" } }`
  parsed and `f false` returned a string. The [type checker](https://github.com/nushell/nushell/blob/0.118.0/crates/nu-parser/src/type_check.rs)
  uses the inferred branch union. Exercise each arm.
- Keep one default per parameter after its type. Remove closure parameters
  from `def` bodies. An alias ending in a value flag now takes the next
  word as its value. A missing value fails to parse.
- Literal `--x=null` uses an integer flag's default. If its type accepts
  `nothing`, null survives. Supply booleans for switches, including when
  forwarding a value typed `any`.

## Zoned dates and calendar math

```nu
let start = 2026-03-07T12:00[America/New_York]
let end = 2026-03-08T12:00[America/New_York]
$end - $start                                     # 23hr
$end | date diff $start --largest day --smallest hour  # {day: 1, hour: 0}
$start + 1day | format date '%H:%M %:z'           # 13:00 -04:00
```

`1day` always lasts 24 hours. `date diff` subtracts the argument from the
input using the input zone unless overridden with `--time-zone`. Use `%:Q`
for the IANA name, `%Z` for its abbreviation and `%:z` for the offset.
Zoned records have a `timezone` name and an `offset` field. Fixed-offset
records store the offset in `timezone` alone. Equality checks the instant.
NUON preserves the zone, which older readers may reject. JSON loses the
zone name. Send a separate zone field when the recipient needs calendar math.

The move to Jiff tightens `into datetime --format` validation. Check invalid
dates, matching weekdays and abbreviated month names. Quote date-like tokens
that must remain text. For integer epochs declare `--unit sec|ms|us|ns`
where appropriate. The default remains nanoseconds.

## Shell, scripts and examples

- Linux and macOS distinguish environment names by case. Use `PWD` for
  hooks and `cd` for changes. `Pwd` is a separate variable. `PATH` still
  accepts case variants. Windows keeps case-insensitive lookup.
  Direct string assignment now runs the matching `from_string` conversion.
  A failed assignment retains the previous value. Use `load-env --no-convert`
  for raw data. Review [environment and HTTP boundaries](security.md).
- Prompt variables are no longer seeded. Explicit legacy variables still
  override `$env.config.prompt`. Use `prompt.left`, `prompt.right` and
  `prompt.transient.right`. The notes describe default closures, but
  `nu --no-config-file` skips [prompt initialization](https://github.com/nushell/nushell/blob/0.118.0/src/run.rs).
  Both `(config default).prompt.left` and `$env.config.prompt.left` were
  null in that mode. Auto-pairing is opt-in via `$env.config.auto_pairs.enable`.
- Imported modules run all `export-env` blocks in order. Reloads can remove
  old exports. Hiding or restoring an overlay keeps the current directory
  unless module code changes it. Avoid using overlays to scope `cd`.
- The release fixes cases where script and `-c` arguments ran as source.
  Keep program text fixed and validate argv. For older Nu, use a data file
  or pass `--stdin` to the child and read `$in` for untrusted text.
  `external_arg` preserves spelling only.
- A final `@structured` extern now decodes direct output. Add `--pipe-only`
  for the 0.117 behavior. `complete` stays raw. Use `help name` for Nu help.
  Both declared and undeclared `--help` can reach the tool. Only a declared
  `--help` bypasses `@structured` argument injection and decoding for help.
  With `@structured [--json] { str trim | str uppercase }` and `extern echo []`,
  `echo demo --help` prints `--JSON DEMO --HELP`. Declaring `--help(-h)`
  yields `demo --help`. Despite the suggestion in the additions section,
  `generate completions --tool-help` keeps `-h` independent and leaves
  `--help` undeclared. Forwarding works without this option.
  See the [generator](https://github.com/nushell/nushell/blob/0.118.0/crates/nu-command/src/system/generate_completions/mod.rs).
- `nu-check --debug` can reject an invalid example block even when import
  only warns. `nu-check examples` runs `export-env` on import even when
  no examples qualify. Trust the module and its imports. It runs examples
  with `--result`, including null. Require a positive expected count before
  execution, then verify the row count and all `pass` statuses.
  `fail` and `error` rows require inspection. See the
  [module test helper](modules-and-scripts.md) and
  [upstream tests](https://github.com/nushell/nushell/blob/0.118.0/crates/nu-command/tests/commands/nu_check_examples.rs).
- Put volatile completers in visible scope and return `options: {cache: false}`.
  Exercise them through `commandline complete`. TUI hooks reserve `action`.
  Wrap rows containing that key in `{action: data, value: $rows}`.
  Use `tui label --titlebar`. Despite its removal warning, `--title` still
  works on 0.118.0, as confirmed by the [label implementation](https://github.com/nushell/nushell/blob/0.118.0/crates/nu-tui/src/commands/label.rs).

## Additional review items from the release notes

These are upstream reports, outside the local behavior tests.

- `http --pool` honors `no_proxy`. Check percent-encoded proxy credentials,
  duplicate headers and transport failures with `--allow-errors`.
- `idx` globs without slashes match file names anywhere. Saved indexes
  loaded with `idx load` are snapshots. Rebuild to see new paths.
- Plaintext history numbering starts at 1. Native clipboard commands and
  the experimental frame painter default on. On Windows use `^clip` to
  request the external executable. Windows `sys cpu` reports zero load averages.
- The evaluator and bulk conversions have upstream speedups. `sort-by` key
  closures now run once per row. Keep keys deterministic. Benchmark your
  own workload before changing resource limits.

## Evidence and reproduction

Verified on 2026-12-20 using the [official stable release](https://github.com/nushell/nushell/releases/tag/0.118.0)
published 2026-12-19 UTC. The stable target and blog baseline are both 0.118.0.

- [Release notes](https://github.com/nushell/nushell.github.io/blob/2392fd268e1ed39ee9f394040610a3b9e865a991/blog/2026-12-19-nushell_v0_118_0.md)
  at docs SHA `2392fd268e1ed39ee9f394040610a3b9e865a991`.
- [Source](https://github.com/nushell/nushell/tree/9d9b5bd62f818f160df11c0e6cea6482fb7459d0)
  at `9d9b5bd62f818f160df11c0e6cea6482fb7459d0`. Fetched main, the
  release tag and the local executable's commit all matched. macOS arm64,
  `aarch64-apple-darwin`, release build with Rust 1.98.1, built
  `2026-12-19 21:25:47 +00:00`. Experimental options were unchanged,
  including `pipefail=true` and `cell-path-types=true`. No plugins loaded.

From the repository root select the intended executable as `nu` and verify
its identity. Use the same absolute path for all checks if PATH may change.

```console
nu --version
nu --no-config-file -c 'version'
nu --no-config-file -c 'nu-check --debug tests/nu-0.118-smoke.nu'
nu --no-config-file tests/nu-0.118-smoke.nu
nu --no-config-file -c 'nu-check --debug tests/ci.nu'
nu --no-config-file tests/ci.nu --expected-version 0.118.0
```

The actual workflow step ran locally from a temporary script outside the
checkout. Each binary rejected a mismatched expected version before running
any suite. The older binaries came from checksum-verified official archives.

| Nu      | Reported commit                            | Local suites passed |
| ------- | ------------------------------------------ | ------------------- |
| 0.115.1 | `798c55d19505fd52f205d7eb32a571b9d06ec9e6` | 3                   |
| 0.116.1 | `b632ef0994e07b5176ec45171e8cee2c127c5563` | 5                   |
| 0.117.0 | `a4819256a2d875ca42c8600242388da291f3beaa` | 6                   |
| 0.118.0 | `9d9b5bd62f818f160df11c0e6cea6482fb7459d0` | 7                   |

The 0.118 suite covers 11 groups. Completion used the engine and TUI used
`tui debug`. GitHub-hosted jobs, Linux, Windows, live terminal interaction,
plugin interoperability, network requests and performance were not tested.
