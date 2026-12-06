let word = "hi"
match try run.capture --text echo $word {
  Ok(captured) => {
    if ! captured.status.ok { print "failed" }
    print captured.stdout.trim()
  }
  Err(error) => print "error"
}
match try run.capture --text sh -c "echo out; echo err >&2; exit 3" {
  Ok(captured) => print f"{captured.status.ok} {captured.stdout.trim()} {captured.stderr.trim()}"
  Err(error) => print "error"
}
match try run.capture --text xsh-definitely-missing-command-bpoz288 {
  Ok(captured) => print "ran"
  Err(error) => print "missing"
}
