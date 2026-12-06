test refused_net { |ctx|
  let source = test.temp_file(ctx, contents: b"proc good() [net, error] { let _ = crypto.ed25519_verify(b\"\", b\"\", b\"\")? }\n")?
  let checked = run.capture --text --accept=[0, 2] "xsht" check $source
  assert checked.status.exited_with(0)
}

test refused_io { |ctx|
  let source = test.temp_file(ctx, contents: b"proc good() [io, error] { let _ = crypto.ed25519_verify(b\"\", b\"\", b\"\")? }\n")?
  let checked = run.capture --text --accept=[0, 2] "xsht" check $source
  assert checked.status.exited_with(0)
}

test refused_inferred { |ctx|
  let source = test.temp_file(ctx, contents: b"proc legacy() { let _ = crypto.ed25519_verify(b\"\", b\"\", b\"\"); run echo hi }\n")?
  let checked = run.capture --text --accept=[0, 2] "xsht" check $source
  assert checked.status.exited_with(0)
}

test splice { |ctx|
  let source = test.temp_file(ctx, contents: b"proc launch(argv: List[Str]) { run @argv }\n")?
  let checked = run.capture --text --accept=[0, 2] "xsht" check $source
  assert checked.status.exited_with(0)
}

test checked_only { |ctx|
  let source = test.temp_file(ctx, contents: b"print \"this runs only when executed\"\nexit 3\n")?
  let checked = run.capture --text "xsht" check $source
  assert checked.status.exited_with(0)
  assert checked.stdout == ""
}

test ordinary_error { |ctx|
  let source = test.temp_file(ctx, contents: b"let n: Int = \"bad\"\n")?
  let checked = run.capture --text --accept=[2] "xsht" check $source
  assert checked.status.exited_with(2)
  assert "err[check.type-mismatch]" in checked.stderr
}

test mixed_diagnostics { |ctx|
  let source = test.temp_file(ctx, contents: b"let n: Int = \"bad\"\nlet name = system.uname()\n")?
  let checked = run.capture --text --accept=[2] "xsht" check $source
  assert checked.status.exited_with(2)
  assert "err[check.type-mismatch]" in checked.stderr
}

test mixed_diagnostics_refused { |ctx|
  let source = test.temp_file(ctx, contents: b"let n: Int = \"bad\"\nproc good() [net, error] { let _ = crypto.ed25519_verify(b\"\", b\"\", b\"\")? }\n")?
  let checked = run.capture --text --accept=[2] "xsht" check $source
  assert checked.status.exited_with(2)
  assert "err[check.type-mismatch]" in checked.stderr
}

test mixed_files { |ctx|
  let unsupported = test.temp_file(ctx, name: "refused.xsh", contents: b"proc good() [net, error] { let _ = crypto.ed25519_verify(b\"\", b\"\", b\"\")? }\n")?
  let invalid = test.temp_file(ctx, name: "invalid.xsh", contents: b"let n: Int = \"bad\"\n")?
  let checked = run.capture --text --accept=[2] "xsht" check $unsupported $invalid
  assert checked.status.exited_with(2)
  assert "err[check.type-mismatch]" in checked.stderr
}

test mixed_files_refusal_last { |ctx|
  let invalid = test.temp_file(ctx, name: "invalid.xsh", contents: b"let n: Int = \"bad\"\n")?
  let unsupported = test.temp_file(ctx, name: "refused.xsh", contents: b"proc good() [net, error] { let _ = crypto.ed25519_verify(b\"\", b\"\", b\"\")? }\n")?
  let checked = run.capture --text --accept=[2] "xsht" check $invalid $unsupported
  assert checked.status.exited_with(2)
  assert "err[check.type-mismatch]" in checked.stderr
}

test unreadable_and_refused_files { |ctx|
  let unsupported = test.temp_file(ctx, name: "refused.xsh", contents: b"proc good() [net, error] { let _ = crypto.ed25519_verify(b\"\", b\"\", b\"\")? }\n")?
  let checked = run.capture --text --accept=[2] "xsht" check missing.xsh $unsupported
  assert checked.status.exited_with(2)
}

test unreadable_file { |ctx|
  let checked = run.capture --text --accept=[2] "xsht" check missing.xsh
  assert checked.status.exited_with(2)
}

test command_plan_refusal_via_path { |ctx|
  let source = test.temp_file(ctx, name: "refused.xsh", contents: b"proc refused() [net, error] { let _ = crypto.ed25519_verify(b\"\", b\"\", b\"\")? }\n")?
  let command = process.command_argv("xsh", ["xsh", source.display()], timeout: 3s)
  let status = process.run(command)?
  assert status.exited_with(0)
}

test command_plan_exit_two_via_path { |ctx|
  let source = test.temp_file(ctx, name: "exit.xsh", contents: b"exit 2\n")?
  let command = process.command_argv("xsh", ["xsh", source.display()])
  let status = process.run(command)?
  assert status.exited_with(2)
}
