let missing = process.command_argv(p"/missing-z5-unix", ["missing"])
let service = process.command_argv("true", ["true"])
for result in [unix.spawn_process_group(missing), unix.spawn_process_group_log(missing, p"log")] {
  if let Err(e) = result { print (e.message) }
}
if let Err(e) = unix.spawn_logged_process_group(service, missing) { print (e.message) }
if let Err(e) = unix.daemon_start(missing, []) { print (e.message) }
