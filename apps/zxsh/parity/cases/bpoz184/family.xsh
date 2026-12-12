error Problem = Bad | Missing
proc failed(reason: Problem) [error] { Err(reason) }
failed(Problem.Bad("broken"))?
