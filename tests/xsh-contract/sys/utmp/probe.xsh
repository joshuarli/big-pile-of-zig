if system.uname()?.sysname == "Linux" {
  let records = unix.read_utmp(p"inputs/utmp.bin")?
  for r in records {
    print f"utmp={r.type},{r.kind},{r.pid},{r.line},{r.id},{r.user},{r.host},{r.termination},{r.exit_status},{r.session},{r.time_sec},{r.time_usec},{r.addr}"
  }
} else {
  print "not-run: utmp records"
}
