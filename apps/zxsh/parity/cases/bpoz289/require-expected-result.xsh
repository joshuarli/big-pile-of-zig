type Answer = {value: Int}
let raw: Any = {value: 42}
let checked: Result[Answer] = raw.require()
let answer = checked?
print ${answer.value}
let wrong: Any = {value: "wrong"}
let rejected: Result[Answer] = wrong.require()
if let Err(problem) = rejected { print ${problem.message} }
