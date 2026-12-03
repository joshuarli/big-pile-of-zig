proc show() -> Result[Any] { print "shown" }
proc label() -> Any { print "labeled" }
let _ = show()?
let _: Any = label()
