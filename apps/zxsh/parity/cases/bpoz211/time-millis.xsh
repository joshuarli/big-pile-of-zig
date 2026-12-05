pure as_duration(ms: Int) -> Duration {
  time.millis(ms)
}

print as_duration(137)
print as_duration(0)
print as_duration(-3)
print as_duration(9223372036854775807)
print time.millis(ms: 42)
