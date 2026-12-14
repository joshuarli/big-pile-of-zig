`agent-run status` and `agent-run wait` cannot track a local run while it is in progress.

**Reproduce** (agent-run at usr b5f474f8, agy 1.5.30, macOS):

```sh
agent-run run agy --model gemini-4-neon-medium --cwd <worktree> --brief brief.md --out <run-dir> --timeout 6h &
sleep 30
ls <run-dir>            # brief.md events.jsonl stderr.log   (no run.json)
agent-run status <run-dir>
# agent-run: cannot read <run-dir>/run.json: ... No such file or directory (os error 2)
```

**Cause.** For local runs, `runner.xsh` builds and saves the record only after the harness process exits (`tools/agent-run/src/runner.xsh:597-626`). Remote runs save a `running` record at launch (`:348-381`), and `refresh_local` (`:502`) already knows how to update one. In the meantime `events.jsonl` already holds the `init` event with the `conversation_id`.

**Expected.** A local run writes a `running` record at launch, like a remote one, so that `status`, `wait` and `resume` work during the run and the conversation ID survives if the launcher is killed.

🤖 Generated with [Claude Code](https://claude.com/claude-code)
