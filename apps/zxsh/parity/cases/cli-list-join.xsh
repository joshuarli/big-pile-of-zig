let roots: List[Str] = ["one", "", "three"]
let empty: List[Str] = []
print roots.join(",")
print f"{roots.join()}:{empty.join("-")}"
let holder = {parts: roots}
print holder.parts.join(separator: " / ")
print untouched.file
proc snapshot() [io] {
  var items = ["before", "edit"]
  print items.join(if true { items = ["after"]; "+" } else { "" })
  print items.join()
}
snapshot()
