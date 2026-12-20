type Observe = proc(name: Str) -> Result[Str, Error]
type Task = {probe: Observe}
proc probe(name: Str) -> Result[Str, Error] { Ok(name) }
proc inspect(tasks: Map[Task], jobs: Int) -> Result[List[Str], Error] {
  ["slow", "fast"] |> par-map(jobs: jobs) { |name|
    let task = tasks.get(name)?
    task.probe(name)?
  } |> collect()
}
let task = Task(probe: probe)
let tasks: Map[Task] = {slow: task, fast: task}
print (inspect(tasks, 2)?.join(","))
