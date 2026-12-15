type Owner = {uid: Int?, gid: Int?}

let dir = p"."
let meta = fs.stat(dir)?
let ids: Owner = {uid: null, gid: meta.gid}
let result = fs.set_owner(dir, ...ids, follow_symlinks: false)
print (result is Ok(_))
let both: Owner = {uid: meta.uid, gid: meta.gid}
print (fs.set_owner(dir, ...both) is Ok(_))

