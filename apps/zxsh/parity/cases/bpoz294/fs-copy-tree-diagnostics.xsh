let target = p"x"
let _ = fs.copy_tree(target)?
let _ = fs.copy_tree(target, target, parents: 1)?
let _ = fs.copy_tree(target, target, recursive: true)?
let stats = fs.copy_tree(target, target)?
let _: Str = stats.files
