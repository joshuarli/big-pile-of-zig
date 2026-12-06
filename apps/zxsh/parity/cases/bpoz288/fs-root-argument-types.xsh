let root = fs.tempdir()?
root.symlink(target: p"t", path: p"a", parents: 1)?
root.mkdir(p"x", mode: "a")?
