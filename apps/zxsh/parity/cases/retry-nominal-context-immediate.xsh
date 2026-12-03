error Problem = Bad
pure attempt() -> Result[Int, Problem] { Err(Problem.Bad("broken")) }
let value = retry [] { ctx "phase" { attempt()? } }?
print $value
