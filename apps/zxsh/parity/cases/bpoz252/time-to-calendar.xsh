for epoch in [0, 1700000000123456789, -1, -86400000000001, 951782400000000000] {
  let c = time.to_calendar(epoch, utc: true)?
  print f"{c.year:04}-{c.month:02}-{c.day:02} {c.hour:02}:{c.minute:02}:{c.second:02}.{c.nanosecond} wd={c.weekday} off={c.offset_seconds}"
}
let local = time.to_calendar(1700000000000000000)?
let explicit = time.to_calendar(1700000000000000000, utc: false)?
print ${local == explicit}
let shifted = time.to_calendar(1700000000000000000 + local.offset_seconds * 1000000000, utc: true)?
print ${shifted.hour == local.hour and shifted.minute == local.minute and shifted.day == local.day}
match time.to_calendar(-9223372036854775807, utc: true) {
  Ok(c) => print "ok ${c.year}"
  Err(failure) => print "failed: ${failure.message}"
}
