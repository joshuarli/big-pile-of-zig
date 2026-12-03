error Problem = Bad
pure attempt() -> Result[Int, Problem] { Err(Problem.Bad("broken")) }
let result: Result[Int, Problem] = retry [] { ctx "phase" { attempt()? } }
let expected: Result[Int, Problem] = Err(Problem.Bad("broken"))
print ${result == expected}
