proc observe(n: Int) [] -> Result[Unit] {}
proc main() [error] { let _ = [1] |> each(observe) }
