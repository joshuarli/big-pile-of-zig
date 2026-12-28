proc make_dir(ctx: TestContext, number: Int) [fs, error] -> Result[Path, Error] {
  let dir = test.temp_dir(ctx, name: "same")?
  fp"{dir}/marker".write(f"{number}")?
  Ok(dir)
}

proc make_file(ctx: TestContext, number: Int) [fs, error] -> Result[Path, Error] {
  test.temp_file(ctx, name: "same", contents: bytes.from_text(f"{number}"))
}

proc check_dirs(dirs: List[Result[Path, Error]]) [fs, error] {
  let paths = [item? for item in dirs]
  for i in range(paths.len()) {
    assert fp"{paths[i]}/marker".read_text()? == f"{i}"
    for j in range(i) {
      assert paths[i] != paths[j]
    }
  }
}

proc check_files(files: List[Result[Path, Error]]) [fs, error] {
  let paths = [item? for item in files]
  for i in range(paths.len()) {
    assert paths[i].read_text()? == f"{i}"
    for j in range(i) {
      assert paths[i] != paths[j]
    }
  }
}

test test_worker_temp_dir_single { |ctx|
  let dirs = [0, 1, 2, 3] |> par-map(jobs: 1) { |number| make_dir(ctx, number) } |> collect()
  check_dirs(dirs)
}

test test_worker_temp_dir_parallel { |ctx|
  let dirs = [0, 1, 2, 3] |> par-map(jobs: 2) { |number| make_dir(ctx, number) } |> collect()
  check_dirs(dirs)
}

test test_worker_temp_file_single { |ctx|
  let files = [0, 1, 2, 3] |> par-map(jobs: 1) { |number| make_file(ctx, number) } |> collect()
  check_files(files)
}

test test_worker_temp_file_parallel { |ctx|
  let files = [0, 1, 2, 3] |> par-map(jobs: 2) { |number| make_file(ctx, number) } |> collect()
  check_files(files)
}

proc make_triplet(ctx: TestContext, n: Int) [fs, error] {
  let empty = test.temp_path(ctx, name: "same/name")
  let dir = test.temp_dir(ctx, name: "same:name")?
  let file = test.temp_file(ctx, name: "same\\name", contents: bytes.from_text(f"{n}"))?
  fp"{dir}/marker".write(f"{n}")?
  Ok({empty, dir, file})
}

test test_worker_temp_shared_parent_sequence { |ctx|
  let parent = test.temp_path(ctx, name:"same_name")
  let rows = range(16) |> par-map(jobs:8) { |n| make_triplet(ctx, n) } |> collect()
  var paths: List[Path] = [parent]
  for i in range(rows.len()) {
    let row = rows[i]?
    assert !row.empty.exists()?
    assert row.file.read_text()? == f"{i}"
    assert fp"{row.dir}/marker".read_text()? == f"{i}"
    for p in [row.empty, row.dir, row.file] {
      assert p not in paths
      paths = paths + [p]
    }
  }
  let end = test.temp_path(ctx, name:"same_name")
  assert end.name() == "same_name-50"
  assert end not in paths
}

proc altered_root(ctx: TestContext, n: Int) [fs,error] -> Result[Path] {
  let altered = {file:ctx.file, name:ctx.name, temp_root:fp"{ctx.temp_root}/custom", core_dir:ctx.core_dir, xsh_bin:ctx.xsh_bin}
  test.temp_file(altered, name:"same", contents:bytes.from_text(f"{n}"))
}

test test_worker_temp_structural_context { |ctx|
  let paths = [0,1,2,3] |> par-map(jobs:2) { |n| altered_root(ctx,n) } |> collect()
  for i in range(paths.len()) {
    let path = paths[i]?
    assert path.read_text()? == f"{i}"
    assert path.parent() == fp"{ctx.temp_root}/custom"
  }
}

proc relative_root(ctx: TestContext, n: Int) [fs,error] -> Result[Path] {
  let altered = {file:ctx.file, name:ctx.name, temp_root:p"relative", core_dir:ctx.core_dir, xsh_bin:ctx.xsh_bin}
  test.temp_file(altered, name:"same", contents:bytes.from_text(f"{n}"))
}

test test_worker_temp_virtual_cwd { |ctx|
  let directory = test.temp_dir(ctx)?
  cd (directory) {
    let paths = [0,1,2,3] |> par-map(jobs:2) { |n| relative_root(ctx,n) } |> collect()
    for i in range(paths.len()) {
      let path = paths[i]?
      assert path.parent() == p"relative"
      assert path.read_text()? == f"{i}"
    }
  }
}

proc make_with_failure(ctx: TestContext, n: Int) [fs,error] -> Result[Path] {
  let path = test.temp_file(ctx, name:"before", contents:bytes.from_text(f"{n}"))?
  if n == 1 { fail "deliberate" }
  Ok(path)
}

test test_worker_temp_settle_and_keep_other_items { |ctx|
  let rows = [0,1,2,3] |> par-map(jobs:2) { |n| make_with_failure(ctx,n) } |> collect()
  assert rows[1] is Err(_)
  assert (rows[0]?).read_text()? == "0"
  assert (rows[2]?).read_text()? == "2"
  assert (rows[3]?).read_text()? == "3"
  assert test.temp_path(ctx).name() == "tmp-5"
}

proc bad_root_file(ctx: TestContext, blocker: Path) [fs,error] -> Result[Path] {
  let altered = {file:ctx.file, name:ctx.name, temp_root:blocker, core_dir:ctx.core_dir, xsh_bin:ctx.xsh_bin}
  test.temp_file(altered, contents:b"unexpected")
}

proc bad_root_dir(ctx: TestContext, blocker: Path) [fs,error] -> Result[Path] {
  let altered = {file:ctx.file, name:ctx.name, temp_root:blocker, core_dir:ctx.core_dir, xsh_bin:ctx.xsh_bin}
  test.temp_dir(altered)
}

test test_worker_temp_filesystem_failure { |ctx|
  let blocker = test.temp_file(ctx, contents:b"original")?
  let files = [0,1] |> par-map(jobs:2) { |_| bad_root_file(ctx,blocker) } |> collect()
  let dirs = [0,1] |> par-map(jobs:2) { |_| bad_root_dir(ctx,blocker) } |> collect()
  for item in files + dirs {
    assert item is Err(_)
  }
  assert blocker.read_bytes()? == b"original"
  assert test.temp_path(ctx).name() == "tmp-6"
}

