use kinds as k
let value = k.Tree(3)
proc check() -> Result[Unit] { return Err(.Failed("why")) }
