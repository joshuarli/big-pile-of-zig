type Original = {value: Result[List[Str], Str]}
type Other = {value: Result[List[Int], Str]}
let source: Original = {value: Ok(["a"])}
let hidden: Record = source
let actual = hidden.require(Other)
assert actual is Err(_)
match actual { Err(problem) => print $problem.message; else => assert false }
