nominal type Reading = {ms: Int}
nominal type Deadline = {ms: Int}
pure left(d: Deadline) -> Int { d.ms }
print ${left(Reading(ms: 1))}
