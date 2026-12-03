error Problem = Bad
pure attempt() -> Result[Int, Problem] { Err(Problem.Bad("broken")) }
let result = retry [] { attempt()? }
result?
