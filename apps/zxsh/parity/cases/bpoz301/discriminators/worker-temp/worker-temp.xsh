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
