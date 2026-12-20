use std/assert

def diagnostic-text [text: string]: nothing -> string {
    $text | ansi strip | str replace --all --regex r#'[\s|]+'# ''
}

def test-tabular-input [root: path] {
    let csv = "id,n,n,n_1,\n007,10,20,30,40"
    let file = ($root | path join rows.csv)
    $csv | save $file
    let rows = (open $file)
    assert equal $rows [{id: '007', n: '10', n_2: '20', n_1: '30', column4: '40'}]
    assert equal ("id\tqty\n007\t2" | from tsv | into int qty) [{id: '007', qty: 2}]
    assert equal (open --raw $file | from csv --infer | get 0.id) 7
    let mismatch = try { $rows | join [{id: 7}] id | collect } catch {|e| $e.details.code }
    assert equal $mismatch 'nu::shell::type_mismatch'
    assert equal ($rows | into int id | join [{id: 7, ok: true}] id | get ok) [true]
    assert equal ([{id: null}] | join [{id: ''}] id) []
    assert equal ([] | transpose -d) {}
    assert error { [{a: 1} {b: 2}] | rename --column {a: b} | collect }
    assert equal ({a: {}, b: [1 2]} | flatten) [{b: 1} {b: 2}]
    let legacy = (^$nu.current-exe -n -c '"id\n007" | from csv --no-infer | to json' | complete)
    assert equal $legacy.exit_code 0
    assert equal ($legacy.stdout | from json) [{id: '007'}]
    let deprecated = (scope commands | where name == 'from csv'
        | get 0.deprecation_info | where flag == 'no-infer')
    assert equal $deprecated.since ['0.118.0']
    assert str contains (diagnostic-text $legacy.stderr) (diagnostic-text $deprecated.0.label)
}

def test-formats [] {
    let xml = '<x xmlns:r="urn:r" id="plain" r:id="rel"/>'
    assert equal ($xml | from xml | get attributes) {id: rel}
    let parsed = ($xml | from xml --namespaces)
    assert equal $parsed.attributes {'xmlns:r': 'urn:r', id: plain, 'r:id': rel}
    assert equal ($parsed | to xml | from xml --namespaces) $parsed
    for text in ['' ' # comment' "#\0\n1" '[1..0..-1]'] {
        assert error { $text | from nuon }
    }
    assert equal ('null' | from nuon) null
    assert equal ("a\0b" | to nuon | from nuon) "a\0b"
    assert equal ("# line\rA=one\rB=two" | from dotenv) {A: one, B: two}
}

def test-patterns-and-parser [] {
    let [{$name, $port = 80, $tag?, ..$extra}] = [{name: web, tls: true}]
    assert equal [$name $port $tag $extra] [web 80 null {tls: true}]
    assert equal ([{n: null} {} {n: 2}] | each {|{$n = 7}| $n }) [7 7 2]
    let mismatch = try { let {$id} = {}; $id } catch {|e| $e.details.code }
    assert equal $mismatch 'nu::shell::pattern_mismatch'
    mut a = 1
    mut b = 2
    [$a, $b] = [$b, $a]
    assert equal [$a $b] [2 1]
    for source in [
        'let r = {n: 1}; let x: string = $r.n'
        'def bad []: nothing -> int { if true { "a" } else { "b" } }'
        'def bad [n = 1 = 2] {}'
        'def bad [] {|x| $x }'
        'alias hex = into int --radix; "ff" | hex'
        'const {$id} = {}'
    ] {
        assert not ($source | nu-check)
    }
    alias hex = into int --radix
    assert equal ('0b10' | hex 16) 2832
    def flags [--x: int = 5, --y: oneof<int, nothing> = 6, --verbose] { [$x $y $verbose] }
    assert equal (flags --x=null --y=null) [5 null false]
    let invalid: any = 5
    let code = try { flags --verbose=$invalid } catch {|e| $e.details.code }
    assert equal $code 'nu::shell::cant_convert'
}

def test-ranges [] {
    let start = 5
    assert equal (1..3..10 | each { $in }) [1 3 5 7 9]
    assert equal ($start..1 | each { $in }) []
    assert error { $start..4..1 | collect }
    assert equal (1..5 | reverse) [5 4 3 2 1]
    assert equal ([a b c d e] | slice 0..2..-1) [a c e]
    assert equal ([a b c d e] | drop nth -2..) [a b c]
    assert (2.5 in 1..3)
    assert (match 2.5 { 1..3 => true, _ => false })
    assert (2.5 in 1..2..3)
    assert (match 2.5 { 1..2..3 => true, _ => false })
    let stepped = try { 4 in 1..3..9 } catch {|e| $e.details.code }
    assert equal $stepped 'nu::shell::range_with_step'
    assert not ('match 4 { 1..3..9 => true, _ => false }' | nu-check)
    assert (7 in [...(1..3..9)])
    assert ((1..3) == [1 2 3])
}

def test-dates [] {
    let start = 2026-03-07T12:00[America/New_York]
    let end = 2026-03-08T12:00[America/New_York]
    assert equal ($end - $start) 23hr
    assert equal ($end | date diff $start --largest day --smallest hour) {day: 1, hour: 0}
    assert equal ($start + 1day | format date '%H:%M %:z') '13:00 -04:00'
    assert equal ($start | to nuon | from nuon | format date '%:Q') America/New_York
    assert equal ($start | to json | from json) '2026-03-07T12:00:00-05:00'
    assert equal ($start | into record | select timezone offset) {timezone: America/New_York, offset: '-05:00'}
    assert not ('offset' in (2026-03-07T12:00Z | into record))
    assert equal (-1 | into datetime --unit ms | into int) (-1000000)
    assert error { '2021-02-30' | into datetime --format '%F' }
}

def test-external-writes [root: path]: nothing -> nothing {
    let file = ($root | path join external.txt)
    let producer = 'print first; print second; exit 7'
    'original' | save $file

    for case in [
        {source: $producer, status: 7, expected: 'original'}
        {source: 'print first; print second', status: 0, expected: "first\n"}
    ] {
        let result = (^$nu.current-exe -n -c $case.source | complete)
        if $result.exit_code == 0 {
            $result.stdout | lines --strict | drop 1 | save --raw -f $file
        }
        assert equal $result.exit_code $case.status
        assert equal $result.stderr ''
        assert equal $result.stdout "first\nsecond\n"
        assert equal (open --raw $file) $case.expected
    }

    'original' | save -f $file
    let early = try {
        ^$nu.current-exe -n -c $producer | collect | lines | drop 1 | save -f $file
    } catch {|e| $e.exit_code }
    assert equal $early 7
    assert equal (open --raw $file) 'original'

    # Reproduce the lost status only on the affected release, using our own file.
    if (version).version == '0.118.0' {
        let late = try {
            ^$nu.current-exe -n -c $producer | lines | drop 1 | collect | save -f $file
        } catch {|e| $e.exit_code }
        assert equal $late null
        assert equal (open --raw $file) "first\n"
    }
}

def test-streams [root: path] {
    def prefix []: list -> list { let n = 1; $in | first $n }
    let seen = ($root | path join seen.txt)
    let output = (1..3 | each {|i| $'($i)' | save --append $seen; $i } | prefix)
    assert equal $output [1]
    assert equal (open --raw $seen) '1'
    assert equal ([1 2 3] | do { let n = length; $in | first $n }) []
    let captured = (^$nu.current-exe -n -c 'print abc' | do { $in | complete })
    assert equal $captured {stdout: "abc\n", exit_code: 0}
    let file = ($root | path join data.txt)
    "one\ntwo\n" | save $file
    let refusal = try { open $file | lines | drop 1 | save -f $file } catch {|e| $e.msg }
    assert equal $refusal 'pipeline input and output are the same file'
    assert equal (open --raw $file) "one\ntwo\n"
    open $file | lines | drop 1 | collect | save -f $file
    assert equal (open --raw $file) "one\n"
    test-external-writes $root
}

def test-errors [] {
    def failing [] { [1 2 3] | each {|i| if $i == 2 { error make {msg: broken} } else { $i } } }
    for action in [{ failing | last } { failing | skip 2 } { failing | drop 2 } { failing | get 2 }] {
        let msg = try { do $action | collect } catch {|e| $e.msg }
        assert equal $msg broken
    }
    assert error { [{a: 1} {b: 2}] | take while {|r| $r.a == 1 } | collect }
    assert error { [] | first --strict 1 }
    assert error { [] | last --strict 1 }
    let stopped = (^$nu.current-exe -n -c '[1 2] | each { exit 7 } | last; print continued' | complete)
    assert equal $stopped {stdout: '', stderr: '', exit_code: 7}
    let handled = (^$nu.current-exe -n -c 'try { error make {msg: x} }; print $env.LAST_EXIT_CODE' | complete)
    assert equal $handled {stdout: "1\n", stderr: '', exit_code: 0}
}

def test-environment [root: path] {
    if $nu.os-info.name != windows {
        with-env {NU_PRO_KEY: upper, nu_pro_key: lower} {
            assert equal [$env.NU_PRO_KEY $env.nu_pro_key] [upper lower]
            assert equal $env.Path $env.PATH
        }
    }
    with-env {ENV_CONVERSIONS: {NU_PRO_PORT: {from_string: {|s| $s | into int}}}} {
        $env.NU_PRO_PORT = '042'
        assert equal $env.NU_PRO_PORT 42
        assert error { $env.NU_PRO_PORT = 'bad' }
        assert equal $env.NU_PRO_PORT 42
        load-env --no-convert {NU_PRO_PORT: '042'}
        assert equal $env.NU_PRO_PORT '042'
    }
    assert equal (config default).prompt.left null
    assert equal (config default).auto_pairs.enable false
    module ordered {
        export-env { $env.NU_PRO_LOG = [a] }
        export-env { $env.NU_PRO_LOG ++= [b] }
    }
    use ordered
    assert equal $env.NU_PRO_LOG [a b]
    do {
        overlay new scratch
        cd $root
        overlay hide scratch
        assert equal $env.PWD $root
        overlay use scratch
        assert equal $env.PWD $root
        overlay hide scratch
    }
}

def test-cli [root: path] {
    let script = ($root | path join args.nu)
    let tokens = ['--x;print marker' 'a)' '&&' '...$nu.pid' '=']
    # Keep the untyped rest parameter as a regression case for legacy scripts.
    for program in [
        'def main [--x, ...args: string]: nothing -> string { $args | to json --raw }'
        'def main [--x, ...args]: nothing -> string { $args | to json --raw }'
    ] {
        $program | save -f $script
        assert (nu-check --debug $script)
        for args in [[$script] ['-c' $program '--']] {
            let result = (^$nu.current-exe -n ...$args ...$tokens | complete)
            assert equal $result.exit_code 0
            assert equal $result.stderr ''
            assert equal ($result.stdout | from json) $tokens
        }
    }
    let reader = 'def main []: oneof<string, nothing> -> string { $in | to nuon }'
    let child = ($root | path join reader.nu)
    $reader | save $child
    assert (nu-check --debug $child)
    let data = '--x;print marker'
    for args in [[$child] ['-c' $reader]] {
        let piped = ($data | ^$nu.current-exe -n --stdin ...$args | complete)
        assert equal $piped.exit_code 0
        assert equal $piped.stderr ''
        assert equal ($piped.stdout | from nuon) $data
        let ignored = ($data | ^$nu.current-exe -n ...$args | complete)
        assert equal $ignored.exit_code 0
        assert equal $ignored.stderr ''
        assert equal ($ignored.stdout | from nuon) null
    }
    for case in [
        {source: '@structured [] { str trim | str uppercase }
extern echo []
echo example', expected: EXAMPLE}
        {source: '@structured --pipe-only [] { str trim | str uppercase }
extern echo []
echo example', expected: example}
        {source: '@structured [--json] { str trim | str uppercase }
extern echo []
echo demo --help', expected: '--JSON DEMO --HELP'}
        {source: '@structured [--json] { str trim | str uppercase }
extern echo [--help(-h)]
echo demo --help', expected: 'demo --help'}
        {source: 'extern echo [--help(-h)]; echo demo -h', expected: 'demo --help'}
        {source: 'extern echo [-h]; echo demo -h', expected: 'demo -h'}
    ] {
        let result = (^$nu.current-exe -n -c $case.source | complete)
        assert equal $result.exit_code 0
        assert equal $result.stderr ''
        assert equal ($result.stdout | str trim) $case.expected
    }
}

# commandline complete resolves the command in the shell's visible scope.
def options [token: record] {
    {completions: [alpha beta], options: {cache: false, filter: true}, fallback: false}
}
def choose [item: string@options] { $item }

def test-tui-and-completion [] {
    let ui = ([a b c] | tui table --id t
        | tui bind g {|| {action: select, id: t, index: 2} }
        | tui debug --size [40 10] --keys [g enter])
    assert equal $ui.action submit
    assert equal $ui.selected c
    assert equal ('choose al' | commandline complete --detailed | get value) [alpha]
}

def test-examples [root: path] {
    let file = ($root | path join sample.nu)
    r#'@example "ok" { square 2 } --result 4
@example "wrong" { square 2 } --result 5
@example "throws" { error make {msg: oops} } --result 0
@example "empty" { null } --result null
@example "omitted" { square 1 }
export def square [x: int]: nothing -> int { $x * $x }'# | save $file
    assert (nu-check --debug --as-module $file)
    let results = (nu-check examples $file)
    assert equal $results.status [pass fail error pass]
    assert equal $results.expected [4 5 0 null]
    assert equal $results.1.actual 4

    let module_file = ($root | path join import_only.nu)
    let marker = ($root | path join imported.txt)
    r#'export-env { "loaded" | save $env.NU_PRO_IMPORT_MARKER }
@example "omitted" { answer }
export def answer []: nothing -> int { 42 }'# | save $module_file
    with-env {NU_PRO_IMPORT_MARKER: $marker} {
        assert (nu-check --debug --as-module $module_file)
        assert not ($marker | path exists)
        assert equal (nu-check examples $module_file | length) 0
        assert equal (open --raw $marker) loaded
    }
}

def main [] {
    assert ((version | get version | into semver) in ('>=0.118.0' | into semver-range))
    let root = (mktemp --directory)
    try {
        test-tabular-input $root
        test-formats
        test-patterns-and-parser
        test-ranges
        test-dates
        test-streams $root
        test-errors
        test-environment $root
        test-cli $root
        test-tui-and-completion
        test-examples $root
    } finally { rm --recursive --force $root }
    assert not ($root | path exists)
    print 'PASS: Nu 0.118 migration smoke tests (11 groups)'
}
