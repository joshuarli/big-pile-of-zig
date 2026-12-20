error Problem = Bad(message: Str)
pure failer() -> Result[Int, Problem] { Err(.Bad("x")) }
let caught = failer() is Err(Problem.Bad)
print $caught
