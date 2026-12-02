proc warn() [io, error] {
  io.write_stderr(text: "first ")
  io.write_stderr("second")?
  print stdout
}
warn()
proc tail() [io] {
  io.write_stderr(" tail")
}
tail()
