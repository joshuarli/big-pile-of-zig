# Agent guide

- Build and test only through `./zig`; see `docs/commands.md`.
- On a host with `/sys/fs/cgroup/experimental`, run builds and test suites outside
  the agent session's 6G leaf:
  `agent-admit --class bench --name bpz-build --memory-max 12G -- ./zig build ...`.
  A build in the session leaf shares its budget; the Zig compiler's parallel
  processes reach 6G, and `memory.oom.group` then kills the session with it.
- New code that allocates comes with an allocation-failure test
  (`docs/testing.md`). Zig conventions and the 0.18 lane are in
  `docs/zig-modernization.md`.
- Open work is in `work/tickets/`, one record per ticket. Change them with [usr intake](https://github.com/joshuarli/usr/blob/main/tools/work/README.md#ticket-intake).
- "Continue the campaign" means the loop in `docs/roadmap.md`, section
  "Working the campaign". Follow its sequence, import procedure, definition of
  done and stop rules.
