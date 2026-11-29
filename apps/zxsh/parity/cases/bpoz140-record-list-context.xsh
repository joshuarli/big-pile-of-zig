type Task = {argv: List[Any]}
type Target = {tasks: List[Task]}
pure target() -> Target { {tasks: [{argv: [1]}]} }
print ${target().tasks.len()}
