error Problem = Bad
pure attempt() -> Result[Int, Problem] { Err(Problem.Bad("broken")) }
let result: Result[Int, Problem] = retry [] { ctx "phase" { attempt()? } }
if let Err(.Bad {message: detail}) = result { print $detail }
if let Err(e) = result { print ${e.message} }
