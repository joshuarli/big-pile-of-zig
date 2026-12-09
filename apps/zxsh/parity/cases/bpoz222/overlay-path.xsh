env ({PATH: "/definitely/missing/bpoz222"}) {
  let h = spawn run PATH=/bin:/usr/bin:/sbin:/usr/sbin echo resolved-using-overlay ?
  let _ = wait h?
}
