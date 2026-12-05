pure nested(entry: RelPath) -> RelPath {
  let result: RelPath = fp"{entry}/device"
  result
}
assert nested(p"sys/example").display() == "sys/example/device"
let local_path: RelPath = p"one"
assert nested(local_path).display() == "one/device"
