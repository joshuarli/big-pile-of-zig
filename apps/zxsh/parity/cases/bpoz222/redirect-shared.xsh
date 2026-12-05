let h = spawn run /bin/sh -c "printf \"first\\n\" >&2; printf \"second\\n\"" 2> shared > shared ?
let _ = wait h?
run /bin/cat shared
