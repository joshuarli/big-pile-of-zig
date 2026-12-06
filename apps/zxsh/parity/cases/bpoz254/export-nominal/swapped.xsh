use clock
let start = clock.Reading(ms: 10)
print ${clock.remaining(start, start)}
