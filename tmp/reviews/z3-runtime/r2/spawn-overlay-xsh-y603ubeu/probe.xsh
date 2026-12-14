let h = spawn run VALUE=underlay /bin/sh -c "printf '%s\\n' \"\$VALUE\"" ?
let _ = wait h?
