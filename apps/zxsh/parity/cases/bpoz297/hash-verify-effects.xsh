proc a(p: Path) [] -> Result[Unit] { return hash.verify_file(p, md5: "x") }
proc c(p: Path) [fs] -> Result[Unit] { return hash.verify_file(p, md5: "x") }
print "unreached"
