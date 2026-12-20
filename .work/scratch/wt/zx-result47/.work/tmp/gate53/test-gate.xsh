use gate_execution
test test_bounded_gate_execution_preserves_finished_failed_and_cancelled_statuses { |ctx|
  test.timeout(ctx, 10s)
  let root = test.temp_dir(ctx, name: "gate-child-status")?
  for raw in [0, 7, 130] {
    let argv = ["sh", "-c", f"exit {raw}"]
    let spec = {stage: "child", target: "fixture", executable: "sh", argv: argv, cwd: root, environment: {}}
    match gate_execution.execute(spec, 1000)? {
      gate_execution.Finished(status) => assert status.shell_code()? == raw
      gate_execution.TimedOut(_) | .CouldNotExecute(_) => test.fail("completed child lost its raw status")
    }
    let output = fp"{root}/output-{raw}"
    let captured = {...spec, argv: ["sh", "-c", f"printf captured; exit {raw}"]}
    match gate_execution.execute(captured, 1000, output:)? {
      gate_execution.Finished(status) => assert status.shell_code()? == raw
      gate_execution.TimedOut(_) | .CouldNotExecute(_) => test.fail("captured child lost its raw status")
    }
    assert output.read_text()? == "captured"
  }
}

test test_bounded_gate_timeout_consumes_leader_and_descendant_cleanup { |ctx|
  if process.parent_pid()? <= 1 { test.skip("requires a supervisor to reap orphaned descendants") }
  test.timeout(ctx, 10s)
  let root = test.temp_dir(ctx, name: "gate-timeout-cleanup")?
  let leader_file = fp"{root}/leader"
  let child_file = fp"{root}/child"
  let source = f"echo $$ > '{leader_file}'; sleep 30 & echo $! > '{child_file}'; wait"
  let spec = {stage: "deadline", target: "fixture", executable: "sh", argv: ["sh", "-c", source], cwd: root, environment: {}}
  match gate_execution.execute(spec, 100)? {
    gate_execution.TimedOut(cause) => assert cause is ProcessError.Timeout {..}
    gate_execution.Finished(_) | .CouldNotExecute(_) => test.fail("deadline did not stop owned work")
  }
  for file in [leader_file, child_file] {
    let pid = file.read_text()?.trim() as Int
    let started = time.monotonic()?
    while process.kill(pid, signal: "0") is Ok {
      test.fail(f"owned process {pid} survived its consumed deadline") when time.monotonic()? - started > 2000000000
      time.sleep(10ms)
    }
  }
}
