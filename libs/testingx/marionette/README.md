# Marionette, for tests

[Marionette](https://github.com/sb2bg/marionette) runs code that takes a
`std.Io` on simulated files, network, clocks and tasks. Every choice comes from
a seed, so a failing run replays exactly. This is v0.13.0 (`d0e76df`, MIT).

It is for tests only. The module exists in a development checkout and not in an
exported package. `zio` stays the only runtime.

## Use it

```zig
const testingx = b.dependency("testingx", .{ .target = target, .optimize = optimize });
tests.root_module.addImport("marionette", testingx.module("marionette"));
```

`libs/net/tests/simulated_test.zig` is the worked example. It runs `net`'s
runtime and TCP pipeline with lost and delayed packets, a server that hangs up
early and a closed port, without a shim. The build also runs it against a copy with a planted leak, which it must catch.
`../donor/marionette/docs/run.md` describes the harness.

Marionette reaches only what goes through `std.Io`. Code that calls libc or the
kernel directly, such as `rootfs.Root.parent`, needs a shim or
[`shakedown`](../../shakedown/README.md), which runs on the real filesystem.

## What is where

- `../donor/marionette/`: upstream's files, never edited. `../donor/marionette.sha256`
  lists their checksums, and `./zig build check` compares them.
- `patches/`: our fixes. The build applies them to a copy.
- `tests/patches.zig`: what each patch changes, and the limits below.
- `apply_patch.zig`: applies a patch, or fails the build when it doesn't fit.

Upstream's `build.zig` is kept but not used. It asks for six third-party
packages that only its own validation programs need, and Zig would fetch them.

## Patches

**0001** hides a file or Unix socket that is being created until its inode is
known. Without it, varied disk latency makes correct code fail: two tasks that
each create a file of their own get `FileNotFound` in 10 of 200 seeds, a task
can be refused by the socket it just bound, and a directory listing gives a new
file the wrong inode in 87 of 200.

## Limits that can fail correct code

- **Replacing or deleting an open file closes its handles.** A real filesystem
  lets a reader finish with the old contents. Here the next read fails with
  `NotOpenForReading`.
- **Deleting entries during a listing hides others.** The listing continues by
  position, so each deletion skips the next entry. A loop that deletes what it
  lists leaves 20 of 40 files behind.

`tests/patches.zig` checks both, so an update that fixes one shows up.

## Replay

A replay capsule holds a run's decisions, trace and settings. It is valid only
for the build that wrote it: v0.12 and v0.13 already use different network
models. Give the build and the code under test in `ReplayIdentity`, and keep the
revision with any capsule worth keeping. Upstream's capsules from v0.7.1 to
v0.13.0 are in `../donor/marionette/tests/fixtures/`, and its suite checks them.

## Check it

```sh
./zig build --build-file libs/testingx/build.zig test-marionette
./zig build --build-file libs/testingx/build.zig test-marionette -Doptimize=ReleaseSafe
```

This runs upstream's own suites on the patched copy. They aren't part of
`test-unit`, which runs `tests/patches.zig` and the `net` tests.

To update, change the commit in `provenance.json`, run
`scripts/import-donor.py sb2bg/marionette`, write the checksum list again and
run both commands. A patch that no longer fits fails the build.

```sh
(cd libs/testingx/donor/marionette && find . -type f ! -name .donor | sed 's|^\./||' |
  LC_ALL=C sort | xargs sha256sum) > libs/testingx/donor/marionette.sha256
```
