+++
title = "ziglint"
+++

Opinionated linting to keep your agent in check.

A compiler does not care that a function is named `_helper`, that an import
is unused, or that a public signature hides a private type. An agent learns
the same way, from the error it gets, and it cannot get one that does not
exist. ziglint is the second reader: 21 rules over the AST, each with a test,
and each with a note that says why the rule exists.

- [Rules](#rules): what the 21 checks cover, and how to turn one off. The [rule reference](rules/) has the note for each.
- [Inline ignores](#inline-ignores): one comment silences one rule on one line, so a deliberate exception costs one line of prose.
- [Reading a rule](#reading-a-rule): `ziglint --explain Z026` prints the note in the terminal, and `--list-rules` prints every code and title.
- [Fix it](#fix-it): `--fix` applies the mechanical edits and re-checks what is left.
- [Limits](#limits): a fix for some rules and not others, no formatting, and nothing a parse cannot see.

# Getting started

## Install

ziglint runs `zig` to find the standard library it lints against, so `zig` must
be on `PATH`. `--zig-lib-path` points it at another lib directory.

With Homebrew, on macOS or Linux:

```sh
brew install --cask baskingspot/tap/ziglint
```

With mise:

```sh
mise use -g github:baskingspot/ziglint
```

With Nix:

```sh
nix run github:baskingspot/ziglint
```

Each [release](https://github.com/baskingspot/ziglint/releases) has a tarball
for `linux-x64`, `linux-arm64`, and `macos-arm64`, a zip for `windows-x64`, and
a `SHA256SUMS` file. The archives are attested, so check a download with:

```sh
gh attestation verify FILE -R baskingspot/ziglint --signer-repo baskingspot/gh-actions
```

From source:

```sh
zig build install -Doptimize=fast --prefix $HOME/.local
```

## Run it

With no arguments, ziglint reads `.ziglint.zon` in the current directory or the
nearest one above it, and lints the paths that file lists:

```console
$ ziglint
Z013: src/Linter.zig:31: unused import 'mem'
```

One line per finding on stderr, `CODE: path: line: what it saw`. The exit
status is 1 when a finding exists or when an input cannot be examined, and 0
otherwise, so a CI job is one line. Pass paths to override the config:

```sh
ziglint src build.zig
```

## Fix it

`--fix` applies the edits rules can make on their own, then reports what is
left. A file is written only when the edited result parses, and the output is
re-rendered with Zig's formatter, so fixed files stay `zig fmt` clean:

```sh
ziglint --fix
ziglint --fix --only Z034 src
```

The rules with a fix are Z007, Z013, Z018, Z025, Z034, and Z039. A rule
without one keeps reporting.

## Configure it

`.ziglint.zon` is a plain Zig object:

```zig
.{
    .paths = .{ "src", "build.zig" },
    .rules = .{
        .Z011 = .{ .enabled = false },
    },
}
```

Every rule is on by default and takes only `.enabled`.

# Rules

Every rule reads the AST that `std.zig.Ast` gives it, plus a module graph built
from `build.zig` and a type resolver for the rules that need one. The [rule
reference](rules/) has the note for each code, and the examples in a note are
the examples the doc tests run.

A rule runs unless the config disables it. `--only` runs nothing else, and `--ignore` drops one rule:

```sh
ziglint --only Z011 src
ziglint --ignore Z030 --ignore Z034 src
```

# Inline ignores

One comment silences one rule for one line or one declaration:

```zig
fn _helper() void {} // ziglint-ignore: Z031
```

```zig
// ziglint-ignore: Z031
fn _other() void {}
```

An ignore names one code. Two codes take two comments, and a comment that
names no code silences nothing.

A block silences a rule between a start and an end marker. The end is optional;
an unterminated block runs to the end of the file:

```zig
// ziglint-ignore-start: Z031
const _one = 1;
const _two = 2;
// ziglint-ignore-end: Z031
```

Both markers take a comma or space separated rule list, and `all` for every
rule. Blocks nest, and `--fix` skips ignored lines.

# Reading a rule

```console
$ ziglint --list-rules
Z003  Parse error
Z005  Type function names should be PascalCase
...
$ ziglint --explain Z026
Z026: Empty catch block suppresses errors
...
```

`--explain` prints the note that the code carries, with the settings your
project overrides first. The note is markdown, so it reads the same in the
terminal and on the [rule reference](rules/).

# Limits

- Not every rule has a fix. A finding always names the line and the rule.
- No formatting. `zig fmt` owns layout, and ziglint does not run it.
- A rule reads what a parse can see. A name built at comptime, a type that only exists after instantiation, and a generated file are out of reach.
- The rules are opinions. A project that disagrees turns one off in `.ziglint.zon` and says why in the commit that does it.
