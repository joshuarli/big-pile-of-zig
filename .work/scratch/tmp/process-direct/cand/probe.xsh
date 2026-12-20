let dir = p"/home/josh/repos/big-pile-of-zig/.work/tmp/process-direct/cand"
let out = fp"{dir}/out"
let err = fp"{dir}/err"
let plan = process.command_argv(p"/bin/sh", ["chosen", "-c", "printf '%s:%s' \"$0\" \"$FLAG\"; cat; printf err >&2; exit 7"], dir, {FLAG: "value"}, b"input", out, err)
let status = process.run(plan)?
print ${status.exit_code() ?? -1}
print ${out.read_text() ?? "missing"}
print ${err.read_text() ?? "missing"}
