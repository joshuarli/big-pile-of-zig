let prefix = "captured:"
pure decorate(value: Str) -> Str { f"{prefix}{value}" }
proc fallback() [io] -> Str { print "default"; "row" }
proc render(value: Str = fallback()) [io] -> Result[Str] {
  defer { print "proc closed" }
  print "proc body"
  decorate(value)
}
stream rows(value: Str) [io] -> Stream[Str] {
  defer { print "stream closed" }
  print "pulled"
  yield value
  print "unreached"
  yield value
}
let idle = rows("idle")
print "created"
let value = render()?
let supplied = render(value: "supplied")?
assert supplied == "captured:supplied"
for item in rows(value) {
  print $item
  break
}
print "done"
