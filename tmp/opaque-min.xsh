type Task = {name: Str}
pure count(tasks: List[Task]) -> Int { tasks.len() }
proc invalid(input: Any) [] -> Int {
  var tasks = []
  tasks = tasks.push(input)
  count(tasks)
}
