type Settlement = {causes: Map[Error]}
var causes: Map[Error] = {}
match "bad".parse_int() {
  Err(failure) => { causes = causes.set("task", failure) }
  Ok(_) => { exit 1 }
}
let saved = Settlement(causes:)
let item = saved.causes.get("task")?
assert item.message != ""
print "preserved"
