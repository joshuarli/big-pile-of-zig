type Task = {name: Str}
pure count(tasks: List[Task]) -> Int { tasks.len() }
proc invalid(input: Any) [] -> Int {
  let tasks: List[Any] = [input]
  count(tasks)
}
