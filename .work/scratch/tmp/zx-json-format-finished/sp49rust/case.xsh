record Owner { uid: Int?, gid: Int? }
let ids = Owner(uid: null, gid: 0)
let result = fs.set_owner(p"no-such-fixture", ...ids, follow_symlinks: false)
print (result is Err(_))
