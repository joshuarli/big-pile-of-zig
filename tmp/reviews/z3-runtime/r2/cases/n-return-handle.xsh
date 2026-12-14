proc start() [process, error] -> Result[ProcessHandle] {
  let h = spawn run /bin/sh -c "sleep 0.1; exit 4" ?
  Ok(h)
}
let h = start()?
let st = wait h?
print (st.shell_code()?)
