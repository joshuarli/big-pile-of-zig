var out = ""
for seconds in [-1, 0, 69, 2 * 3600 + 15 * 60, 25 * 3600 + 4 * 60] {
  out = out + f"duration {seconds} {time.duration_compact(seconds)}\n"
}
out = out + f"millis {time.millis(1000)} {time.millis(-5)}\n"
out = out + f"seconds {time.seconds(2)} {time.seconds(-1)}\n"
out = out + f"epoch {time.from_calendar(1970, 1, 1, utc: true)?}\n"
out = out + f"leap-epoch {time.from_calendar(2000, 2, 29, utc: true)?}\n"
p"effects/duration-epoch.txt".write(out)
io.write_stdout(out)?
