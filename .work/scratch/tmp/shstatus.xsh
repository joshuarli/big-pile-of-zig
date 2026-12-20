let dir = p".work/tmp"
let out = fp"{dir}/sh-out"
let err = fp"{dir}/sh-err"
let plan = process.command_argv(p"/bin/sh", ["sh", "-c", "printf '%s' \"$FLAG\"; cat; printf err >&2; exit 7"], dir, {FLAG: "value"}, b"input", out, err)
let status = process.run(plan)?
print $status.kind
if let Ok(code) = status.exit_code() { print $code } else { print "no-exit" }
let ob = out.read_bytes()?
print ${ob.utf8() ?? "bad"}
let et = err.read_text()?
print $et
