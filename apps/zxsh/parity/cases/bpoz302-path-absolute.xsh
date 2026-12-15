let relative = path.absolute("missing-parent/../missing-child")?
assert relative == fp"{fs.cwd()?}/missing-child"
assert path.absolute(path: p"//a/./b/../c")? == p"/a/c"
