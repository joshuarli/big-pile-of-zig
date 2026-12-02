proc cleanup() [error] -> Result[Unit] { fail "cleanup" }
stream rows() [error] -> Stream[Int] { defer cleanup()?; yield 1 }
proc main() [io, error] { for item in rows() { print f"{item}"; break } }
