proc o(n: Int) [] -> Result[Unit] { error.fail("stop") }
proc f() [error] -> Int { let _ = [1] |> each(o); 3 }
print ${f()}
