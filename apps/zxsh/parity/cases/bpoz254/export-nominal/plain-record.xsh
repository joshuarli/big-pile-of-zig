use clock
let plain = {ms: 10}
print ${clock.remaining(clock.Deadline(at_ms: 20), plain)}
