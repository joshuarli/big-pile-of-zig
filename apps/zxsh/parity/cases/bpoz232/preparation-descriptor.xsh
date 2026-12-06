test via_shell { |ctx|
  let source = test.temp_file(ctx, name: "lookup.xsh", contents: b"proc lookup() [net, error] { let _ = dns.lookup(\"g.com\")? }\n")?
  let status = run.status --accept=[0, 2] sh -c "xsh \"\$1\"" sh $source
  assert status.exited_with(0)
}

test via_grandchild { |ctx|
  let source = test.temp_file(ctx, name: "lookup.xsh", contents: b"proc lookup() [net, error] { let _ = dns.lookup(\"g.com\")? }\n")?
  let outer = test.temp_file(ctx, name: "outer.xsh", contents: b"let p = args[0]\nrun xsh $p\n")?
  let status = run.status --accept=[0, 2] xsh $outer $source
  assert status.exited_with(0)
}

test check_via_shell { |ctx|
  let source = test.temp_file(ctx, name: "lookup.xsh", contents: b"proc lookup() [net, error] { let _ = dns.lookup(\"g.com\")? }\n")?
  let status = run.status --accept=[0, 2] sh -c "xsht check \"\$1\"" sh $source
  assert status.exited_with(0)
}

test check_via_grandchild { |ctx|
  let source = test.temp_file(ctx, name: "lookup.xsh", contents: b"proc lookup() [net, error] { let _ = dns.lookup(\"g.com\")? }\n")?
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
