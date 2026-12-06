let plan = process.command_argv("/bin/echo", ["/bin/echo", "ran"])
if let Err(failure) = linux.run_in_namespaces(plan, unshare: ["bogus"]) { print $failure.message }
if let Err(failure) = linux.run_in_namespaces(plan, map_root_user: true) { print $failure.message }
if let Err(failure) = linux.run_in_namespaces(plan, propagation: "private") { print $failure.message }
if let Err(failure) = linux.run_in_namespaces(plan, mount_proc: p"/proc") { print $failure.message }
if let Err(failure) = linux.run_in_namespaces(plan, unshare: ["user"], uid: -1) { print $failure.message }
if let Err(failure) = linux.run_in_namespaces(plan, propagation: "sideways", unshare: ["mnt"]) { print $failure.message }
let _ = linux.run_in_namespaces(plan, unshare: ["nope"])?
