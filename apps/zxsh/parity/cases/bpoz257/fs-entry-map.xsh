test test_entry { |ctx|
  let root = test.temp_dir(ctx, name: "type-entry")?
  fp"{root}/file.txt".write("entry")
  let entry: Any = fs.files(root, stat: false, gitignore: false) |> first()?
  assert [entry is Record, entry is Map[Any], entry is Map[Str]] == [true, false, false]
  let full: Any = fs.files(root, gitignore: false) |> first()?
  assert [full is Record, full is Map[Any]] == [true, true]
}
