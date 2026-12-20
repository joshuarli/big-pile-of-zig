pure bad(labels: Set[Str]?) -> Set[Str] {
  labels ?? set.from([2])
}
print "must not run"
