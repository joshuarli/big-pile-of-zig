proc nested() [] -> Result[Result[Unit]] { return try { Ok() } }
proc predicate() [] -> Result[Bool] { return try { false } }
print (nested() is Ok(Ok(_)))
print (predicate() is Ok(false))
