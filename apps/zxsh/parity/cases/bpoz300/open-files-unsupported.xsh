if let Err(e) = linux.open_files(1) { print "open_files ${e.message}" }
if let Err(e) = linux.open_files() { print "open_files default" }
let pid = process.current_pid()?
let files = linux.open_files()?.collect()
print (files |> any { |file| file.pid == pid and file.fd_label == "cwd" })
