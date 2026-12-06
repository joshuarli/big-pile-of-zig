# Origin: BPOZ-307, XSH 2c92eebef: core/tests/test-grep.xsh check_group runs process.run in par-map workers.
type Outcome = {item: Int, status: Int, out: Str}

proc run_item(scratch: Path, item: Int) [fs, process, error] -> Outcome {
  let out = fp"{scratch}/{item}.out"
  let err = fp"{scratch}/{item}.err"
  let plan = process.command_argv(p"/bin/sh", ["/bin/sh", "-c", f"sleep 0.2; echo item {item}; exit {item % 3}"], scratch, {LC_ALL: "C"}, p"/dev/null", out, err)
  let status = process.run(plan)?
  Outcome(item: item, status: status.exit_code()?, out: out.read_text()?)
}

test test_process_run_in_parallel_workers { |ctx|
  let scratch = test.temp_dir(ctx, name: "par-map-run")?
  var items: List[Int] = []
  for index in range(24) { items += [index] }
  let got: List[Outcome] = items |> par-map(jobs: 12) { |item| run_item(scratch, item) } |> collect()
  assert got.len() == 24
  for index in range(24) {
    assert got[index].item == index
    assert got[index].status == index % 3
    assert got[index].out == f"item {index}\n"
  }
}
