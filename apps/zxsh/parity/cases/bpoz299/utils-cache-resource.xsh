var calls = 0

proc create_root(label: Str) [fs, error] -> FsRoot {
  calls += 1
  fs.tempdir()?
}

let first_root = utils.cache(create_root, ["root"]).require(FsRoot)?
let second_root = utils.cache(create_root, ["root"]).require(FsRoot)?
first_root.write(p"cached", "value")?
assert second_root.read_text(p"cached")? == "value"
assert calls == 1
first_root.close()?
print $calls
