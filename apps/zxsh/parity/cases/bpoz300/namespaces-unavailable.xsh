let plan = process.command_argv("/bin/echo", ["/bin/echo", "ran"])
match linux.run_in_namespaces(plan, unshare: ["user", "net"], map_root_user: true) {
  Ok(status) => print "ok ${status.shell_code()?}"
  Err(failure) => print "err ${failure.message}"
}
let status = linux.run_in_namespaces(plan)
print "${status is Ok(_)}"
let _ = linux.run_in_namespaces(plan, unshare: ["mnt"])?
