let target = p"x"
fs.set_owner(target, uid: "0")?
fs.set_owner(target, owner: 0)?
fs.set_owner(target, 0, 0, false, 1)?
