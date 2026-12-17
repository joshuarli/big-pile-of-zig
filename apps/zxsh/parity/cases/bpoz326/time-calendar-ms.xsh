proc main() {
  let stamp = 1797171959801
  let fields = time.to_calendar_ms(stamp, utc: true)?
  assert fields.year == 2026 and fields.month == 12 and fields.day == 13
  assert fields.hour == 14 and fields.minute == 25 and fields.second == 59
  assert fields.nanosecond == 801000000 and fields.offset_seconds == 0
  let before = time.to_calendar_ms(-1, utc: true)?
  assert before.year == 1969 and before.month == 12 and before.day == 31
  assert before.hour == 23 and before.minute == 59 and before.second == 59
  assert before.nanosecond == 999000000
  let future = time.to_calendar_ms(16725225600000, utc: true)?
  assert future.year == 2500 and future.month == 1 and future.day == 1
  print "ok"
}
