##! Module fixture.
type Wide = {name: Str, rank:Int}
## Contract method.
export pure get() -> Map[Str,Wide] { {a: {name:"a",rank:1}} }
