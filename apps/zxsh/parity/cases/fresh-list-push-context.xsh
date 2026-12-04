pure count(tasks: List[Int]) -> Int { tasks.len() }
let data: Any = 7
let opaque: List[Any] = [].push(data)
print ${count([].push(3)) + opaque.len()}
