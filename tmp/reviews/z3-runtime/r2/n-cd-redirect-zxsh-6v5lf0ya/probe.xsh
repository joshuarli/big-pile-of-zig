p"sub".mkdir()?
cd (p"sub") {
  run /bin/echo hi > out
  let h = spawn run /bin/pwd ?
  let _ = wait h?
}
print (p"sub/out".exists()?) (p"out".exists()?)
