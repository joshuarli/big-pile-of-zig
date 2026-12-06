##! Nominal readings for the paired export.

## Holds milliseconds on a clock.
export nominal type Reading = {ms: Int}

## Holds a deadline.
export nominal type Deadline = {at_ms: Int}

nominal type Hidden = {ms: Int}

## Ends a budget after a reading.
export pure deadline_after(start: Reading, budget_ms: Int) -> Deadline {
  Deadline(at_ms: start.ms + budget_ms)
}

## Reports what is left.
export pure remaining(deadline: Deadline, now: Reading) -> Int {
  if now.ms >= deadline.at_ms { 0 } else { deadline.at_ms - now.ms }
}

## Reads a hidden value through an exported call.
export pure hidden_ms(ms: Int) -> Int {
  Hidden(ms:).ms
}
