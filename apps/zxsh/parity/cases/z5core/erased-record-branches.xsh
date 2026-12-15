proc pick(setting: Str) -> Record {
  let vars: Record = if setting == "LC_ALL" { {LC_ALL: "C"} } else { {LC_ALL: "", LC_COLLATE: "C"} }
  vars
}
let a = pick("LC_ALL")
let b = pick("other")
print "done"
