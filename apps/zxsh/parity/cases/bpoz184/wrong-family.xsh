error Problem = Bad | Missing
error Other = Invalid
proc failed(reason: Problem) [error] -> Result[Unit, Other] { Err(reason) }
