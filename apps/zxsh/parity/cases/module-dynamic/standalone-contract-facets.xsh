type Plugin = module { export pure increment(value: Int = 1) -> Int }
type Missing = module { export let missing: Int }
type Exact = exact module { export let missing: Int }
type Optional = module { export optional let label: Str }
p"plugin.xsh".write("##! An incompatible callable export.\n## Returns text instead of an integer.\nexport pure increment(value: Int = 1) -> Str { f\"{value}\" }\n")
let loaded = module.load(p"plugin.xsh")?
match loaded.require(Plugin) {
  Err(is MismatchedExport) => print "rejected"
  else => exit 98
}
match loaded.require(Missing) {
  Err(is MismatchedExport) => exit 97
  else => print "missing is distinct"
}
match loaded.require(Missing) {
  Err(is MissingExport) => print "missing"
  else => exit 96
}
let multiple = loaded.require(Exact)
assert multiple is Err(is MissingExport)
assert multiple is Err(is UnexpectedExport)
let optional = loaded.require(Optional)
assert optional is Ok(_)
let checked_optional = optional?
test.error_kind(checked_optional.get("label"), "missing-field")
proc invoke() -> Result[Int] {
  let module_value = module.load(p"plugin.xsh")?
  let checked = module_value.require(Plugin)?
  Ok(checked.increment())
}
assert invoke() is Err(is MismatchedExport)
