# dirs

Platform directory discovery for XSH: the unmodified `ziglibs/known-folders`
snapshot at `c7a8a19` plus an adapter for the naming and environment rules of
Rust `directories` 6.0.0 (`ProjectDirs`, `UserDirs`, `BaseDirs`).

The library resolves paths only. It has no runtime, no global state and no
filesystem effects; the caller owns the allocator, the `std.Io` and the returned
strings. It does not create directories, unlike XSH's `fs.project_root`, which
calls `create_dir_all` after discovery.

## API

```zig
const dirs = @import("dirs");

var environ = try std.process.Environ.Map.init(alloc);
defer environ.deinit();
try environ.put("HOME", "/home/jane");

const cache = try dirs.projectPath(
    alloc, io, &environ,
    "dev", "Example Org", "My App",
    .cache, .{},
);
const templates = try dirs.userPath(alloc, io, &environ, .templates, .{});
```

`projectPath` accepts `.cache`, `.config`, `.config_local`, `.data`,
`.data_local`, `.runtime` and `.state`. `userPath` accepts `.home`, `.audio`,
`.desktop`, `.documents`, `.downloads`, `.fonts`, `.pictures`, `.public`,
`.templates` and `.videos`. Both return `?[]const u8`; `null` means the platform
has no such directory (macOS runtime, state and templates; Linux runtime when
`XDG_RUNTIME_DIR` is absent or not absolute).

`Options.home_fallback` is used when `HOME` is unset or empty. Without it those
cases return `null`.

## Environment and naming contract

- Only absolute `XDG_*` values are accepted. Unset, empty and relative values
  fall back to the platform default, as in `dirs-sys`.
- On macOS, `XDG_*` values are ignored; directories are under `$HOME/Library`.
- Linux project naming lowercases the application and removes its whitespace;
  qualifier and organization are ignored. macOS builds a bundle identifier
  from the non-empty parts of qualifier, organization and application, with
  spaces replaced by `-` in the latter two.
- Linux templates come from `<XDG_CONFIG_HOME or $HOME/.config>/user-dirs.dirs`
  using `XDG_TEMPLATES_DIR`, with `$HOME/`-relative or absolute quoted values,
  POSIX backslash escapes and last-entry-wins. macOS has no templates dir.
  That file is read at its host path with normal symlink resolution, as in
  `dirs-sys`; no confinement is claimed. Supported targets are macOS and Linux;
  another target fails to compile.

## Known differences from XSH

- XSH's `dirs-sys` uses `getpwuid_r` when `HOME` is unset or empty. This
  library takes the resolved path in `Options.home_fallback` instead, so it
  needs no libc link. Pass the passwd home to match XSH.
- Linux application lowercasing is ASCII-only; Rust's `to_lowercase` also
  maps non-ASCII case.
- The donor's `xdg-user-dir-lookup` applies a 511-byte line limit when reading
  `user-dirs.dirs`; `dirs-sys` reads whole lines. Other user directory kinds
  inherit that limit; `templates` does not.
- Windows known folders are out of scope.

## Security

There is no attacker or shared secret in scope: the inputs are the owner's own
environment and user configuration. `user-dirs.dirs` is size-bounded to 1 MiB
and parsed as data, never executed. Environment values are copied into a
filtered map without interpretation.

## Verification

The recorded cases in `tests/xsh-contract/dirs` are replayed by
`./zig build test-unit -Dmodule=dirs`. Their probes launch the XSH baseline
binary in a child process with an explicit environment, because the Rust crate
reads the process environment and not XSH's scoped environment overlay. The
shell command bodies in those probes are constants that pass the executable
and script as positional arguments; no input becomes shell code.
Observations are normalized to values that are identical on macOS and Linux
so one `expected.zon` can be replayed on both hosts.
