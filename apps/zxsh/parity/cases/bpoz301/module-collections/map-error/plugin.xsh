##! Module fixture.
error Bad = Failed
## Contract method.
export pure get() -> Result[Map[Str,Int],Error] { Err(Bad.Failed("bad")) }
