stream values() -> Stream[Int] { defer { print "cleanup" }; let _ = "bad".parse_int()?; yield 1 }
proc read() [io, error] -> Result[Unit] { for n in values() { print $n } }
read()?
