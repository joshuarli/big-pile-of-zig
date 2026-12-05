proc o(n: Int) [] -> Result[Unit] { error.fail("stop") }
proc f() [] { let _ = [1] |> each(o) }
f()
