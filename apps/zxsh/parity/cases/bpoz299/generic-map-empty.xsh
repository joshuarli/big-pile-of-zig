pure choose(left, right, take_left: Bool) {
  if take_left { left } else { right }
}
let populated = {["key"]: 42}
print (choose(map.empty(), populated, true).len())
print (choose(populated, map.empty(), true).len())
