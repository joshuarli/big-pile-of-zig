tempdir work {
  let output = fp"{work}/out"
  let marker = fp"{work}/done"
  let plan = process.command_argv("/bin/sh", ["sh", "-c", "cat; printf error >&2; : > \"$1\"", "sh", marker], stdin: b"data", stdout: output, stderr: output)
  let _ = process.spawn(plan)?
  var attempts = 0
  while attempts < 100 {
    if marker.exists()? { break }
    attempts += 1
    time.sleep(10ms)?
  }
  assert marker.exists()?
  print (output.read_text()?)
}
