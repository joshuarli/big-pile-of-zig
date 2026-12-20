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
