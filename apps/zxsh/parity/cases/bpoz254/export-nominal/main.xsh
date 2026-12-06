use clock
let start = clock.Reading(ms: 10)
let deadline = clock.deadline_after(start, 50)
let later: clock.Reading = clock.Reading(ms: 25)
let readings: List[clock.Reading] = [start, later]
print ${deadline.at_ms} ${clock.remaining(deadline, later)} ${readings[1].ms} ${clock.hidden_ms(4)}
print ${start == clock.Reading(ms: 10)} ${start == later}
let maybe: clock.Deadline? = if start.ms > 5 { deadline } else { null }
print ${(maybe ?? deadline).at_ms}
