proc work(tag: Str) [error] -> Result[Unit] { return error.fail(f"failure {tag}") }
defer { print "last" }
defer { let zero = 0; let _ = 1 / zero }
let failure = work("one")
failure?
