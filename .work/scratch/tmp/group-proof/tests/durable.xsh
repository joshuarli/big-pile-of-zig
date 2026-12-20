test atomic_replace { |ctx|
  let dir = test.temp_dir(ctx)?
  let root = fs.open_root(dir)?
  root.write_atomic(p"result", "first", durability: .Barrier)?
  root.write_atomic(p"result", b"second", mode: 0o600, durability: .Full)?
  assert root.read_text(p"result")? == "second"
}
