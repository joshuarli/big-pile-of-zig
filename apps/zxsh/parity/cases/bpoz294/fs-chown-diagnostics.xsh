let target = p"x"
let me = user.current()?
let _ = fs.chown(target)?
let _ = fs.chown(target, 0)?
let _ = fs.chown(target, me, follow: true)?
let _ = fs.chgrp(target, group.current()?, follow_symlinks: 1)?
