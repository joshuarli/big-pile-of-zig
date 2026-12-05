type Box[T] = {value: T?}
proc show(b: Box[Int?]) {
  if b.value != null {
    let inner = b.value
    print ${inner ?? -1}
  } else {
    print "empty"
  }
}
show({value: 5})
show({value: null})
let a: Box[Int?] = {value: 4}
let r = match a.value { null => 0, else => 1 }
print $r
