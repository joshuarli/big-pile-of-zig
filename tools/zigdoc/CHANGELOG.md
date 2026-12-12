# Changelog

Changes a user of zigdoc notices, newest first, in the
[Keep a Changelog](https://keepachangelog.com/en/1.1.0/) form.

## [Unreleased]

zigdoc runs on Zig 0.17, and reads a project's modules there again. Zig 0.17 removed the build runner zigdoc used on older versions and made the serialized build configuration the way a tool reads a build, so 0.17 reads that instead.

### Added

- Zig 0.17 support, for the toolchain and for the projects it reads. A module symbol resolves on 0.17, and so does a dependency's symbol.
- A module that imports the standard library reads it, so a field typed `std.mem.Allocator` resolves instead of stopping the walk.

### Changed

- zigdoc is built with Zig 0.17, and `zigdoc @init` writes a Zig 0.17 project.
- The `AGENTS.md` from `@init` names where the org's libraries and skills are indexed, `baskingspot.dev/llms.txt`, and how to read a guide as markdown.
- ziglint is a tool in the development shell rather than a build dependency, the way every other repo in the org runs it.
- `--dump-imports` gives each module a `root` with a `kind` of `source`, `generated`, or `pending`, so a generated label is not mistaken for a path and a module only a running step produces is listed with the step that names it. A name several compile steps import is listed once, the module a symbol lookup keeps.

### Fixed

- `zigdoc stdx.buffer.Array` looked for the standard library, because `stdx` starts with the same three letters as `std`.
- A symbol lookup could crash while reading an alias whose module was loaded during the lookup.
- The symbol resolution tests ran nowhere. They run in `zig build test` again.
- A module whose root source file `b.addWriteFiles()` or `b.addOptions().createModule()` writes resolves on Zig 0.17. That is a fourth answer to #11, not options 1, 2, or 3 as written: a root that `b.addWriteFiles` or `b.addOptions` writes resolves exactly from the bytes the configuration already carries, and every other generated root names the step that produces it.

## [0.6.0] - 2026-11-24

zigdoc moves to the baskingspot org, and the releases with it: a zip for Windows, a Homebrew cask, and an attestation on every archive. The command works as it did, apart from one module lookup fix.

### Added

- A zip for `windows-x64`, beside the tarballs for `linux-x64`, `linux-arm64`, and `macos-arm64`.
- A Homebrew cask, `brew install --cask baskingspot/tap/zigdoc`. The release installs it on macOS and on Linux before it reaches the tap.
- A `SHA256SUMS` file and a sigstore attestation on every release, so `gh attestation verify` names the workflow that built a download.

### Changed

- zigdoc lives at `baskingspot/zigdoc`. The install commands and the releases move with it, and the old GitHub URLs redirect.
- A module whose root source file a build step generates now resolves. zigdoc runs the step that produces the file before it reads the module.
- `zigdoc @init` writes a longer `AGENTS.md`, with design priorities, naming, ownership, and file-size rules, and a `build.zig` whose test step runs ziglint.
