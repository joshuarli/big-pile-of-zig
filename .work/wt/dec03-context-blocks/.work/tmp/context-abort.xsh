ctx "abort region" {
  defer { print "cleanup" }
  exit 17
}
