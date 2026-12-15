type Owner = {uid: Int?, gid: Int?}
proc owner(raw: Str, group_only = false) [error] -> Result[Owner, Error] {
  if group_only {
    return {uid: null, gid: raw.byte_len()}
  }
  if "." in raw {
    if let Ok(parsed) = owner(raw.replace(".", with: ":")) {
      return parsed
    }
  }
  let parts = raw.split(":")
  Ok({uid: parts[0].byte_len(), gid: if parts.len() > 1 { parts[1].byte_len() } else { null }})
}
pure depth(n: Int, step = 1) -> Int {
  if n <= 0 { 0 } else { 1 + depth(n - step) }
}
let a = owner("ab.cde")?
print "${a.uid ?? -1} ${a.gid ?? -1}"
let b = owner("xyz", group_only: true)?
print "${b.uid ?? -1} ${b.gid ?? -1}"
print (depth(4))
print (depth(6, step: 2))
