nominal type Package = {id: Str}
pure label(item: Union[Package, Int]) -> Str {
  match item {
    pkg is Package => pkg.id
    total is Int => f"{total}"
  }
}
print (label(Package(id: "first"))) (label(3))
let item: Union[Package, Int] = Package(id: "second")
print (item is Package)
