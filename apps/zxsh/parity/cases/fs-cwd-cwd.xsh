let cwd: Path = fs.cwd()?
assert cwd.exists()?
assert cwd == fs.cwd()?
