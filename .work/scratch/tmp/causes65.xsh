error Problem = Failed(message: Str)
let depth = env.int("DEPTH", 3)?
var current: Error = Problem.Failed(message: "leaf")
var saved: Error = current
for index in range(depth) {
  let attached = Err(Problem.Failed(message: "translation"), cause: current)
  current = match attached { Err(failure) => failure; else => current }
  if index == depth / 2 { saved = current }
}
assert saved.message == "translation"
let outcome: Result[Unit] = Err(current)
outcome?
