proc observe(n: Int) [] -> Result[Unit] { print $n; return error.fail("stop") }
proc main() [error] { defer { print "cleanup" }; let _ = [1, 2] |> tee(observe) }
