let h = spawn run --accept=[0] /bin/sh -c "printf '%s\n' \"\$@\"" probe --cpumax=0 VALUE=argument ?
let _ = wait h?
