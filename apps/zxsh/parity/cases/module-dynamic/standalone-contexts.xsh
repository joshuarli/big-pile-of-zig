type Plugin = module { export let value: Int }
p"plugin.xsh".write("##! Plugin.\n## Answer.\nexport let value: Int = 7\n")
let observed: Result[Int] = try {
  let loaded = module.load(p"plugin.xsh")
  let handle = loaded?
  let required = handle.require(Plugin)
  let checked = required?
  checked.value
}
assert observed? == 7
let missing: Result[Int] = try {
  let loaded = module.load(p"absent.xsh")
  let _ = loaded?
  1
}
test.error_kind(missing, "module-load")
proc observe_later() [fs, io, error] -> Result[Unit] {
  defer {
    let result = module.load(p"absent.xsh")
    test.error_kind(result, "module-load")
    print "observed in cleanup"
  }
  print "body"
  Ok()
}
observe_later()?
