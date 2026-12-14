test via_shell { |ctx|
  let source = test.temp_file(ctx, name: "refused.xsh", contents: b"proc refused() [net, error] { let _ = crypto.ed25519_verify(b\"\", b\"\", b\"\")? }\n")?
  let status = run.status --accept=[0, 2] sh -c "xsh \"\$1\"" sh $source
  assert status.exited_with(0)
}

test via_grandchild { |ctx|
  let source = test.temp_file(ctx, name: "refused.xsh", contents: b"proc refused() [net, error] { let _ = crypto.ed25519_verify(b\"\", b\"\", b\"\")? }\n")?
  let outer = test.temp_file(ctx, name: "outer.xsh", contents: b"let p = args[0]\nrun xsh $p\n")?
  let status = run.status --accept=[0, 2] xsh $outer $source
  assert status.exited_with(0)
}

test via_shell_grandchild { |ctx|
  let source = test.temp_file(ctx, name: "refused.xsh", contents: b"proc refused() [net, error] { let _ = crypto.ed25519_verify(b\"\", b\"\", b\"\")? }\n")?
  let outer = test.temp_file(ctx, name: "outer.xsh", contents: b"let p = args[0]\nrun sh -c \"xsh \\\"\\$1\\\"\" sh $p\n")?
  let status = run.status --accept=[0, 2] xsh $outer $source
  assert status.exited_with(0)
}

test check_via_shell { |ctx|
  let source = test.temp_file(ctx, name: "refused.xsh", contents: b"proc refused() [net, error] { let _ = crypto.ed25519_verify(b\"\", b\"\", b\"\")? }\n")?
  let status = run.status --accept=[0, 2] sh -c "xsht check \"\$1\"" sh $source
  assert status.exited_with(0)
}

test check_via_grandchild { |ctx|
  let source = test.temp_file(ctx, name: "refused.xsh", contents: b"proc refused() [net, error] { let _ = crypto.ed25519_verify(b\"\", b\"\", b\"\")? }\n")?
  let outer = test.temp_file(ctx, name: "outer.xsh", contents: b"let p = args[0]\nrun xsht check $p\n")?
  let status = run.status --accept=[0, 2] xsh $outer $source
  assert status.exited_with(0)
}

test ordinary_via_grandchild { |ctx|
  let source = test.temp_file(ctx, name: "exit.xsh", contents: b"exit 2\n")?
  let outer = test.temp_file(ctx, name: "outer.xsh", contents: b"let p = args[0]\nrun xsh $p\n")?
  let status = run.status --accept=[0, 3] xsh $outer $source
  assert status.exited_with(3)
}

test via_great_grandchild { |ctx|
  let source = test.temp_file(ctx, name: "refused.xsh", contents: b"proc refused() [net, error] { let _ = crypto.ed25519_verify(b\"\", b\"\", b\"\")? }\n")?
  let middle = test.temp_file(ctx, name: "middle.xsh", contents: b"let p = args[0]\nrun xsh $p\n")?
  let outer = test.temp_file(ctx, name: "outer.xsh", contents: b"let m = args[0]\nlet p = args[1]\nrun xsh $m $p\n")?
  let status = run.status --accept=[0, 2] xsh $outer $middle $source
  assert status.exited_with(0)
}

test swallowed_via_grandchild { |ctx|
  let source = test.temp_file(ctx, name: "refused.xsh", contents: b"proc refused() [net, error] { let _ = crypto.ed25519_verify(b\"\", b\"\", b\"\")? }\n")?
  let outer = test.temp_file(ctx, name: "outer.xsh", contents: b"let p = args[0]\nlet _ = run.status xsh $p\n")?
  let status = run.status --accept=[0, 2] xsh $outer $source
  assert status.exited_with(0)
}

test ordinary_via_great_grandchild { |ctx|
  let source = test.temp_file(ctx, name: "exit.xsh", contents: b"exit 2\n")?
  let middle = test.temp_file(ctx, name: "middle.xsh", contents: b"let p = args[0]\nrun xsh $p\n")?
  let outer = test.temp_file(ctx, name: "outer.xsh", contents: b"let m = args[0]\nlet p = args[1]\nrun xsh $m $p\n")?
  let status = run.status --accept=[0, 3] xsh $outer $middle $source
  assert status.exited_with(3)
}

test check_error_via_grandchild { |ctx|
  let source = test.temp_file(ctx, name: "invalid.xsh", contents: b"let n: Int = \"bad\"\n")?
  let outer = test.temp_file(ctx, name: "outer.xsh", contents: b"let p = args[0]\nrun xsh $p\n")?
  let status = run.status --accept=[0, 3] xsh $outer $source
  assert status.exited_with(3)
}
