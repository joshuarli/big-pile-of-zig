for name in ["TERM", "SIGTERM", "sigint", "kill", "9", "0", "64", "128", "129", "-1", "BOGUS", "", "IOT", "CLD", "POLL", "USR1", "STOP", "CONT"] {
  match process.signal(name) {
    Ok(s) => print "${name}: ${s.name} ${s.number}"
    Err(e) => print "${name}: ${e.message}"
  }
}
test.error_kind(process.signal("BOGUS"), "invalid-signal")
