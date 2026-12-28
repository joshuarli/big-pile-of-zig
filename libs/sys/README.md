# sys

Daemon signal names use the host signal numbers. Capture excludes KILL, STOP and CHLD.

The Unix and Linux system interfaces XSH calls, grouped by XSH's module files.
The library contains no interpreter, `Value` type or runtime; callers own
allocation, descriptors and deadlines. `zoptia/zoptia0netlink` at
`278078e90c7f2ab9e726e8c8c7ed9790711a0e47` was used only as a wire-format and
test reference; no source from it is imported.

## Contract

- `linux.net_constants` is the complete generic 64-bit ABI table XSH prints
  from `linux.net_constants()`. `linux.netlink` decodes bounded datagrams,
  aligned attributes and acknowledgments; a truncated message, attribute or
  acknowledgment is an error. `decodeMessages` and `collect` return messages
  whose payloads are duplicated and released with `freeMessages`. `collect`
  accepts any datagram-capable descriptor so its receive path can be tested off
  Linux. `Socket.open`, `portId`, `request`, `requestWithTimeout`, `routeRequest`
  and `genericFamilyId` are Linux-only and assign one sequence and port id per
  request. Collection continues through NLMSG_DONE, validates
  sequence and port on every message, and honors a whole-exchange deadline;
  a kernel EACCES/EPERM becomes `error.PermissionDenied`.
- `linux.mount` parses the option classes XSH recognises (remount, bind, move,
  propagation and free-form data) in the kernel's priority order and issues
  `mount`, `umount2`, `swapon` and `swapoff`. `linux.module` covers
  `init_module`, `finit_module`, `delete_module` and `modinfo` fields.
- `linux.capabilities`, `linux.ipc`, `linux.namespace`, `linux.cgroup`,
  `linux.landlock` and `linux.pid1` expose the prctl/semctl/`/proc` surfaces
  XSH observes, with argument validation before any handle is opened.
- `linux.sampling` decodes a `/proc`-style root, including processes with
  parenthesised names containing spaces and disks with optional counters.
  `linux.device` provides `ifreq`, block geometry and signature offsets, and
  the fixed sg_io/NVMe command envelopes. `linux.block_discovery.discover`
  reads a caller-supplied sysfs block root into an owned path-sorted snapshot;
  derived `/dev` paths are names only and no block device is opened.
- `unix.poll` validates at most 64 distinct descriptors with only `readable`
  and `writable` interests and reports ready, hangup and invalid entries.
  `unix.daemon` validates signal names and classifies wait statuses;
  `unix.sessions` decodes the 384-byte utmp record.
- `user`, `group`, `rlimit` and `sched` provide account-record parsing, Linux
  prlimit calls, policy/ioprio/affinity names and packing. `confinement`
  validates the paths a Landlock plan declares, and `linux.landlock` builds the
  ruleset that denies everything else.
  Namespace listing skips processes that vanish between the scan and reading
  their namespace links; other I/O errors are reported.

Supported targets are macOS arm64 (portable wire decoders and record parsers)
and Linux aarch64 and x86_64 (the full surface). Every syscall entry point
returns `error.UnsupportedPlatform` on other targets; this is the named
fallback for the portable subset rather than an untested mechanism.

## Tests

- `wire_test.zig` covers constants, netlink framing, limits, policies, IPC
  validation, poll requests, account parsing, module metadata and ioctl
  layout. `netlink_test.zig` covers aligned multi-message datagrams, multipart
  collection through NLMSG_DONE, sequence and peer mismatches, truncation,
  receive deadlines, generic-netlink header skipping and permission-error
  classification. `consumer_check.zig` instantiates every public netlink entry
  point as an external consumer and is compiled for both supported Linux
  targets in addition to the host.
- `linux_test.zig` replays proc, capability, namespace and read-only sysfs
  block-discovery fixtures, including ordinary class symlinks, missing and
  malformed attributes, partition-marker ordering and saturating size.
- `unix_test.zig` builds a byte-exact utmp fixture and decodes both address
  families.
- `privileged_test.zig` performs a real tmpfs mount and module lookup when
  `CAP_SYS_ADMIN` is present and prints `not-run` otherwise.
- `xsh_contract.zig` replays the eleven cases recorded from XSH
  `88c37ad65c5261e6b0ca11ace62347496119a425` under
  `tests/xsh-contract/sys`. The five Linux-only probes record the same
  normalized not-run marker on macOS and Linux, so the oracle check is
  host-independent; their real behavior is asserted by the unit lanes.

## Differences from XSH

- XSH's value layer, span diagnostics, error kinds and script-visible
  commands are not reproduced; errors are Zig error sets and errno numbers.
- Live account lookups read `/etc/passwd` and `/etc/group` directly instead of
  linking libc's `getpwnam`/`getgrnam`; host names and ids therefore come from
  the caller's root filesystem.
- Netlink replies are bounded and checked for truncation and sequence/port
  mismatch; the reference's receive path did neither.
- `Socket.requestWithTimeout` bounds each receive with a caller-supplied
  deadline, but the kernel dump-interruption retry is not implemented: a
  NLMSG_DONE carrying an error is reported rather than the dump restarted.
- Device storage commands carry wire layouts and argument validation.
  Read-only block-device discovery now has an explicit caller-root fixture
  interface corresponding to XSH's `block_device_record` at
  `88c37ad65c5261e6b0ca11ace62347496119a425`. It preserves the
  pinned XSH signed saturating formula `size = sectors * logical block size`
  even though Linux's sysfs size counter uses 512-byte units. Do not use the
  reported size as physical geometry when logical sectors differ. Discovery
  is an eager owned snapshot rather than XSH's lazy stream; the caller
  releases it with `freeDevices`. Sysfs attributes are bounded (4 KiB)
  and parsed as ASCII counters; cancellation and allocation failures escape
  instead of being silently mapped to defaults. Kernel device names are
  kept as raw bytes. Full ZXSH command integration, fake block-device
  fixture replay, partition writers and privileged product verification
  remain open.
- Landlock/PID1 helpers build rulesets and set flags; they do not fork, exec
  or own the supervisor's wait loop.
