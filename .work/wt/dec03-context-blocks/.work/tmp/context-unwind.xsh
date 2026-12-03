ctx "outer" { ctx "inner" {
  defer { error.fail("cleanup")? }
  defer { print "cleanup finished" }
  error.fail("primary")?
} }
