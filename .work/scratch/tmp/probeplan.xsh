let zxsh = p"/home/josh/repos/big-pile-of-zig/apps/zxsh/.zig-cache/6e1bcb43d29b52e8fa04e9c10801c5f807f45ea68e8ef81640c5e184bed50c49/o/9cb8d233420b93123cf5d1bf54ccb7a0/zxsh"
let probe = p".work/tmp/argv0probe.xsh"
let out = p".work/tmp/probeplan-out"
let err = p".work/tmp/probeplan-err"
let plan = process.command_argv(zxsh, ["chosen", probe], p".", {}, b"", out, err)
let status = process.run(plan)?
print $status.kind
if let Ok(code) = status.exit_code() { print $code } else { print "no-exit" }
print ${out.read_text() ?? "no out"}
print ${err.read_text() ?? "no err"}
