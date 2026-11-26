var out = ""
let summer = time.from_calendar(2024, 7, 1, 12, 0, 0)?
let summer_fields = time.to_calendar(summer)?
let clock_format = "%H:%M %z"
out = out + f"summer {summer} {summer_fields.hour} {summer_fields.offset_seconds} {time.format(summer, clock_format)?}\n"
let winter = time.from_calendar(2024, 1, 1, 12, 0, 0)?
let winter_fields = time.to_calendar(winter)?
out = out + f"winter {winter} {winter_fields.hour} {winter_fields.offset_seconds} {time.format(winter, clock_format)?}\n"
out = out + f"gap-strict {time.from_calendar(2024, 3, 10, 2, 30) is Err(_)}\n"
let gap = time.from_calendar(2024, 3, 10, 2, 30, normalize: true)?
let gap_format = "%F %T %z"
let gap_text = time.format(gap, gap_format)?
let normalized = if gap_text == "2024-03-10 01:30:00 -0500" or gap_text == "2024-03-10 03:30:00 -0400" {
  "resolved"
} else {
  gap_text
}
out = out + f"gap-normalized {normalized}\n"
io.write_stdout(out)?
