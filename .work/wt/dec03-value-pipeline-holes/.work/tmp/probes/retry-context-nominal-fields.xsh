error Problem = Bad(code: Int)
pure attempt() -> Result[Int, Problem] { Err(Problem.Bad(4)) }
let result: Result[Int, Problem] = retry [] { ctx "phase" { attempt()? } }
let expected: Result[Int, Problem] = Err(Problem.Bad(4))
print ${result == expected}
