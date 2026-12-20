# Nushell Data & Type System Reference

## Contents

- Type hierarchy, annotations, scalars, and collections
- Conversions and Nu 0.114 type checking
- Guards, coercion, records, tables, and lists
- Null safety, discriminated unions, and Polars boundaries

## Type Hierarchy

```
any
├── nothing (null/void)
├── bool
├── int
├── float
├── number (int | float)
├── string
├── datetime
├── duration
├── filesize
├── binary
├── range
├── glob
├── list<T>
├── record<K: V, ...>
├── table<T> (list<record<T>>)
├── closure
├── cell-path
├── custom (semver, semver-range, plugin values)
└── error
```

## Type Annotations

### Function signatures

```nu
# No types (accepts any)
def func [x] { ... }

# Typed parameters
def func [x: int, y: string] { ... }

# Pipeline types
def func []: string -> int { ... }

# Both pipeline and parameters
def func [multiplier: int]: list<int> -> list<int> {
    $in | each {|x| $x * $multiplier }
}

# Optional parameters with defaults
def func [
    x: int
    y: int = 10             # Default value
    --flag                  # Named flag (boolean switch)
    --option: string        # Named param (oneof<string, nothing> if not passed)
    --foo: string = 'bar'   # Named param with default value
] { ... }
```

Nu 0.114+ models optional parameters and named parameters without defaults as
unions with `nothing`:

```nu
def maybe-add [x?: int] {
    # $x is oneof<int, nothing>
    ($x | default 0) + 1
}

def with-default [x?: int = 0] {
    # $x is int
    $x + 1
}
```

### Complex types

```nu
def func [items: list<string>] { ... }
def func [matrix: list<list<int>>] { ... }
def func [config: record<host: string, port: int>] { ... }
def func [data: table] { ... }
def func [transform: closure] { ... }
def func [value: oneof<int, string, nothing>] { ... }
```

### Type annotations for custom commands

```nu
# Shapes valid for parameter annotations
any, binary, bool, cell-path, closure, datetime, duration, filesize,
float, glob, int, list, nothing, number, range, record, string, table

# Special shapes
path       # String with ~ and . expansion
directory  # Subset of path, only directories for tab-completion
```

## Built-in Scalar Types

### Numbers

```nu
42                    # int
0xFF                  # hexadecimal
0o77                  # octal
0b1010                # binary
10_000                # underscore separator

3.14                  # float
1.5e-3                # scientific notation
inf                   # infinity
-inf                  # negative infinity
NaN                   # not a number
```

### Dates and durations

```nu
date now                              # Current datetime
'2024-01-15' | into datetime
'2024-01-15T10:30:00Z' | into datetime

1sec, 5min, 2hr, 3day, 1wk           # Duration literals
500ms + 2sec                          # 2sec 500ms
(date now) + 5day                     # 5 days from now
(date now) - 1wk                      # 1 week ago
```

### Filesizes

```nu
1kb, 500mb, 2gb, 1tb                 # Filesize literals
1024 | into filesize                  # 1.0 KiB
100mb + 50mb                          # 150mb
1gb / 4                               # 250mb
```

### Binary data

```nu
0x[01 FF 3A 00]                      # Binary literal
'hello' | into binary                # String to binary
0x[68656c6c6f] | decode utf-8        # Binary to string
open --raw file.bin                   # Read raw binary
```

### Glob patterns

```nu
glob *.rs                             # Current dir
glob **/*.rs                          # Recursive
glob **/*.{rs,toml}                   # Multiple extensions
glob **/*.rs --exclude [**/target/**] # With exclusions
glob **/*.rs --depth 2                # Max depth
glob '[A-Z]*' --no-file --no-symlink  # Only directories
glob '(?i)readme*'                    # Case-insensitive (wax syntax)
```

## Collection Types

### Lists

```nu
[1 2 3]                               # list<int>
['Alice' 'Bob']                       # list<string>
[[1 2] [3 4]]                         # list<list<int>>
[]                                    # Empty list
```

### Records

```nu
{name: 'Alice', age: 30}              # Create
{}                                     # Empty record
{user: {name: 'Alice', contact: {email: 'a@b.com'}}}  # Nested
```

### Tables (list of records)

```nu
let users = [
    {name: 'Alice', age: 30}
    {name: 'Bob', age: 25}
]
```

Structured decoders can infer a homogeneous array of records as a table:

```nu
'[{"name":"Alice"},{"name":"Bob"}]' | from json | describe
# => table<name: string>

'[{"name":"Alice"},{"name":"Bob"}]'
| from json
| describe --detailed
| get type
# => list
```

A table remains list-like and satisfies `list` command parameters. Avoid a
guard that only checks whether plain `describe` starts with `list`; it will
reject valid tables. Use a typed `list` boundary when the command owns the
error, or inspect the structured top-level type with `describe --detailed`.

### Ranges

```nu
1..5                  # Inclusive: [1, 2, 3, 4, 5]
1..<5                 # Exclusive end: [1, 2, 3, 4]
1..3..10              # Second value 3 gives step 2: [1, 3, 5, 7, 9]
1..5 | reverse        # Nu 0.118+: [5, 4, 3, 2, 1]
seq char a e          # Character sequence: [a, b, c, d, e]
```

## Type Conversions

```nu
42 | into string               # '42'
'42' | into int                # 42
3.7 | into int                 # 3 (truncates)
'3.14' | into float            # 3.14
42 | into float                # 42.0
'true' | into bool             # true
1 | into bool                  # true
0 | into bool                  # false
'hello' | into binary          # binary representation
'2024-01-15' | into datetime   # datetime
1024 | into filesize           # 1.0 KiB
60 | into duration --unit sec  # 1min
'*.rs' | into glob             # glob type
'1.2.3-alpha.1' | into semver  # semver custom value
'>=1.0.0' | into semver-range  # semver range custom value
```

## Nu 0.114 Type Checking

Nu 0.114 preserves more type information at parse time. This is useful because
bad scripts fail before doing work, but old annotations may need cleanup.

```nu
# $in is typed from the surrounding pipeline, so this is a parse-time mismatch
2 | $in + 'foo'

# Pipeline let bindings preserve input type
42 | let x
scope variables | where name == '$x' | get type.0  # int

# def bodies are checked against declared pipeline signatures
def accepts-int []: int -> int { $in }
def bad []: string -> int { accepts-int }          # string input rejected
```

Conditionals now produce union output types. Without an `else` or `_` fallback,
the output includes `nothing`:

```nu
if $ok { 42 }                 # oneof<int, nothing>
if $ok { 42 } else { 0 }      # int

match $state {
    ready => 1
    failed => 'error'
    _ => 0
}                             # oneof<int, string>
```

`enforce-runtime-annotations` is enabled by default in Nu 0.114, so runtime
assignment annotations are checked too:

```nu
let value: int = (if $ok { 42 } else { null })  # errors when branch returns null

# Mutable declarations use `mut`, not Rust-style `let mut`.
mut errors: list<string> = []
$errors = ($errors | append 'invalid input')
```

## Type Checking and Guards

```nu
42 | describe                  # 'int'
[1 2 3] | describe             # 'list<int>'
{a: 1} | describe              # 'record<a: int>'

# Type guard pattern
def safe-process [value: any] {
    match ($value | describe) {
        'int' => ($value * 2)
        'string' => ($value | str uppercase)
        _ => null
    }
}

# Type predicates. `describe --detailed` reports both native lists and tables
# with the top-level type `list`; plain `describe` renders tables as `table<...>`.
def is-list-like []: any -> bool {
    ($in | describe --detailed | get type) == 'list'
}
```

## Type Coercion Rules

Nushell does **NOT** auto-coerce types except in string interpolation:

```nu
'5' + 3                 # TYPE ERROR
$'Value: (42)'          # 'Value: 42' (interpolation auto-converts)
42 == '42'              # false (different types, no coercion)
42 == ('42' | into int) # true (explicit conversion)
```

## Record Operations

```nu
$rec1 | merge $rec2                # Merge (right-biased)
[$r1 $r2 $r3] | into record       # Merge many records
$rec | update name {|r| $'Dr. ($r.name)' }  # Update field
$rec | insert active true          # Insert new field
$rec | insert z {|r| $r.x + $r.y }  # Computed field
$rec | upsert count {|r| ($r.count? | default 0) + 1 }  # Update or insert
$rec | reject password secret_key  # Remove fields
$rec | select name age email       # Keep only these fields
$rec | items {|k, v| ... }         # Iterate key-value pairs
$rec | transpose key val           # Convert to table
```

### Dynamic field access

```nu
let field_name = 'age'
$record | get $field_name          # Access by variable
$record | update $field_name 42    # Update by variable

# Dynamic field selection
let fields = if $detailed { [id name email] } else { [id name] }
$table | select ...$fields
```

## Table Operations

```nu
$table | where age > 25                        # Filter rows
$table | insert retired {|row| $row.age > 65 } # Add column
$table | rename -c {age: years}                 # Rename column
$table | group-by status --to-table             # Group by
$table | transpose name data                    # Transpose

# Joins
$users | join $orders user_id                   # Inner join
$users | join --left $orders user_id            # Left join
$users | join --outer $orders user_id           # Outer join

# Group-by aggregations
$sales | group-by category --to-table | insert stats {|g| {
    count: ($g.items | length)
    total: ($g.items | get price | math sum)
    avg: ($g.items | get price | math avg)
}}
```

### Spreadsheet imports

`from xlsx` and `from ods` return a **record of sheet-name -> table**, not a
single table. In Nu 0.114, use the new header controls:

```nu
open workbook.xlsx                       # record of sheet tables
open workbook.xlsx | get Sheet1          # one sheet table

open workbook.xlsx --raw | from xlsx --noheaders
open workbook.xlsx --raw | from xlsx --first-row 0
open workbook.xlsx --raw | from xlsx --prefer-integers
```

Use `--noheaders` when the first non-empty row is data, `--first-row 0` when
leading empty rows must be preserved or a specific row should start import, and
`--prefer-integers` when whole-number floats should become `int`.

## List Operations

```nu
$list | enumerate | where {|e| $e.index > 5 }  # Filter with index
$list | reduce --fold 0 {|it, acc| $acc + $it } # Accumulate with initial
[1 2 3 4] | reduce {|it, acc| $acc - $it }      # Without fold: ((1-2)-3)-4
$list | window 3                                 # Sliding window
$list | chunks 100                               # Batched processing
$list | flatten                                  # Flatten nested lists
$list | skip while {|x| $x < 100 }              # Skip while condition true
$list | take while {|x| $x < 1000 }             # Take while condition true
$list | uniq                                     # Remove duplicates
$list | union $other                             # Deduplicated union
$list | intersect $other                         # Deduplicated intersection
$list | difference $other                        # Values only in left list
$list | combinations 2                           # Lazy k-combinations
$list | permutations                             # Lazy permutations
$list | sort-by field                            # Sort
$list | reverse                                  # Reverse order
```

For SemVer lists, convert before sorting or comparing:

```nu
['1.10.0' '1.2.0'] | each { into semver } | sort
'1.2.3' | into semver | semver bump minor       # 1.3.0
'1.2.3' | into semver | $in in ('>=1.0.0' | into semver-range)
```

## Null Safety Patterns

```nu
$record.field?                       # null if field missing (no error)
$record.field? | default 'N/A'       # Provide fallback
if ($record.field? != null) { ... }  # Check existence
$list | default -e $fallback         # Default for empty collections
$input | default 'anonymous'         # Default for null values
$input | default (-1)                # Parenthesize a negative positional value
$input | default -- -1               # Or terminate flag parsing explicitly
```

Ordinary expressions passed to `default` are eager: `$x | default
$rec.maybe_missing` throws for an absent field even when `$x` is non-null.
A closure literal is evaluated only when a default is needed; use
`$x | default { expensive-fallback }` to defer the work. A bare closure variable
has different semantics: `default $closure` uses that closure as the value.
These distinctions were CLI-verified on 0.117.0; the lazy literal is existing
behavior clarified in that release, not a new 0.117-only feature.

## Discriminated Unions Pattern

```nu
let result = {type: 'success', value: 42}
let error = {type: 'error', message: 'Failed'}

match $result.type {
    'success' => $result.value
    'error' => { print -e $result.message; null }
}
```

## Dataframes (Polars)

Everything above describes Nushell's **native**, row-oriented `record` / `table` /
`list`. For large datasets and heavy columnar analytics (multi-million row
group-by, joins, aggregations, big CSV/Parquet), Nushell also offers **Polars
dataframes** through the `polars` plugin — a separate, column-oriented data
structure (`polars_dataframe` / `polars_lazyframe`), not a native `table`.

Rule of thumb: native `table` for small/interactive data and tight integration
with the Nushell command set; Polars dataframes for large-scale or columnar work.
Convert with `polars into-df` / `polars into-lazy` (in) and `polars into-nu`
(back out). See [Dataframes](dataframes.md) for the full guide.

## Nu 0.116 data-boundary updates

For 0.116 targets, `default 5 a.b` fills a nested field while `default 5 'a.b'`
targets a literal dotted key. `flatten` renames nested fields that collide with
top-level columns to `<parent>_<field>` in either field order. This is not a
general lossless guarantee: on 0.116.0, an existing column with that generated
name can still collide, silently overwriting a value depending on field order.
Check generated names or explicitly rename conflicting fields before flattening
when all values must be preserved.
Nu 0.117 fixes this generated-name data loss by raising
`nu::shell::column_defined_twice` in both field orders; rename conflicts before
flattening. The [0.117 regression suite](../tests/nu-0.117-smoke.nu) verifies the
error after consuming the stream, while the 0.116 suite keeps versioned expectations.
`update cells --recursive` transforms leaf values in nested lists/records, so
use type guards for heterogeneous leaves. Record spreads into internal/custom
commands forward named flags: null omits a flag unless its type accepts
`nothing`. See [Nu 0.116 Migration](nu-0.116-migration.md) for examples and tests.

## Nu 0.117 types and record operations

Use `type Point = record<x: float, y: float>` to name an annotation, then compose
it with `type Polygon = list<Point>`. Aliases must precede their uses; exported
aliases need an explicit named/list/star import. Custom types such as `semver`
are also supported in signatures. `oneof<string, int>` prefers a numeric
literal over string, so quote `'007'` to retain its spelling.

For direct field operations, use `record where` to filter, `record each` to
rebuild keys/values, `record walk` for recursive values, and `record apply` for
a record of field conversions:

```nu
{name: ' alice ', age: '42'} | record apply {name: {str trim}, age: {into int}}
{a: 1, b: 2} | record where value > 1
```

`record each` silently replaces duplicate generated keys with the later value;
check uniqueness if all fields must survive. `record apply --strict` rejects
missing target fields; without it they are skipped. Consume streamed table
results when asserting conversion errors. `update cells { ... } a b` replaces
the deprecated `--columns [a b]` form and now propagates closure errors.

`group-by --to-table` preserves typed key identity in 0.117, separating `true`
from `'true'` and distinct filesizes with equal display strings. Default record
output still groups display strings and omits null. `get ...$paths` always
returns a list of values, even with one/zero paths; spread strings are literal
column names, so spread `$.a.b` for nesting. Table `math sum a` now aggregates
column `a` into one record; for a list in each row use `update a { math sum }`.

See [Nu 0.117 Migration](nu-0.117-migration.md) for complete contracts and evidence.

## Nu 0.118 data contracts

```nu
let orders = "sku,qty\n007,10\n008,2" | from csv | into int qty
$orders | sort-by qty | each {|{$sku, $qty}| [$sku $qty] }
```

- Keep identifiers as strings on both sides of `join`. CSV and TSV readers
  now preserve field spelling. `--infer` can turn `007` into `7`. Check
  duplicate headers because later columns now get suffixes.
- Destructure a single row with `let {$id, ..$rest} = $row`. A table needs
  a list pattern such as `let [{$id}] = $rows` for exactly one row.
  `$id?` binds null if absent. `$id = 0` also replaces explicit null, so
  use a key-presence test when null has meaning.
- A range iterates upward. `5..1` is empty and `5..4..1` errors. Slice-like
  commands count negative end positions from the back. `in` and `match` test
  bounds and reject nondefault steps. `1..2..3` has the default step of one.
  Spread a finite range for discrete membership or a list parameter.
- A zoned date record carries `timezone` and `offset`. A fixed-offset record
  has only `timezone` for that information. Compare `format date '%:Q'`
  alongside the instant to verify zone preservation.

See [Nu 0.118](nu-0.118-migration.md) for examples and regression evidence.
