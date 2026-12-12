type Owner = {uid: Int?, gid: Int?}

proc owner(group_only: Bool) [error] -> Result[Owner, Error] {
  return {uid: null, gid: 7} when group_only
  return {uid: 3, gid: null}
}

let first = owner(true)?
assert first.uid == null
assert first.gid == 7
let second = owner(false)?
assert second.uid == 3
assert second.gid == null

proc default_owner() [error] -> Result[Owner, Error] {
  {uid: null, gid: null}
}

assert (default_owner()?).uid == null
