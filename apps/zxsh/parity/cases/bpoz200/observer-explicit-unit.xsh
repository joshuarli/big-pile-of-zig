proc o(n: Int) [] -> Result[Unit] { Ok() }
proc f() [error] -> Unit { let _ = [1] |> each(o) }
f()
