let root = fs.open_root(p".")?
let entry = root.readlink_result(p"target-1023")?
assert entry.state == "observed"
let target = entry.target ?? p""
let length = target.bytes().len()
print $length
