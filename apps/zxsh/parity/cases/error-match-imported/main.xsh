use shapes as s
pure explain(problem: s.Lookup) -> Str {
  match problem {
    s.Lookup.Missing {name} => f"missing {name}",
    s.Lookup.Denied => "denied",
  }
}
assert explain(s.Lookup.Missing(name: "key")) == "missing key"
assert explain(s.Lookup.Denied("no")) == "denied"
print "ok"
