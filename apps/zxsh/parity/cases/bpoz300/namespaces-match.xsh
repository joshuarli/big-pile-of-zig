let plan = process.command_argv("/bin/echo", ["/bin/echo", "ran"])
match linux.run_in_namespaces(plan, unshare: ["user", "mnt"], map_root_user: true, fork: true, join: [p"/nonexistent/ns"], root: null, cwd: p"/", gid: 0, uid: 0, drop_groups: true, propagation: "private", mount_proc: null) {
  Err(failure) => print "err ${failure.message}"
  Ok(_) => print "ran"
}
