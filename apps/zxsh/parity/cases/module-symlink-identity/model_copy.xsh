##! Shared errors.
## A missing value.
export error Trouble = Missing(reason: Str)
## Return the missing value.
export pure missing() -> Result[Int, Trouble] { Err(Trouble.Missing("broken")) }
