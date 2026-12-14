env ({ZV: "scoped"}) {
  let h = spawn run /bin/sh -c "printf '%s\\n' \"\$ZV\"" ?
  let _ = wait h?
}
