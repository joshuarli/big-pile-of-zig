let marker = "not-run: Linux-only observation normalized"
if system.uname()?.sysname == "Linux" {
  let records = unix.read_utmp(p"inputs/utmp.bin")?
  assert records.len() == 4
  assert records[0].kind == "boot_time"
  assert records[1].addr == "192.0.2.7"
  assert records[3].addr == "2001:db8::1"
  print $marker
} else {
  print $marker
}
