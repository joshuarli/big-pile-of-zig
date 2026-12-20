test xsh_tool_options { |ctx|
  let source = r"""print ${args.join(",")}"""
  let explicit = test.run_xsh(ctx, source, xsh_args: ["--"], script_args: ["--", "one"])?
  assert explicit.stdout == "--,one\n"
  let startup = test.run_xsh(ctx, source, xsh_args: ["--startup"])?
  assert startup.status == 2
  assert startup.stderr == "xsh: --startup does not take arguments\n"
  assert startup.stdout == ""
  for flag in ["--version", "-V"] {
    let version = test.run_xsh(ctx, source, xsh_args: [flag])?
    assert version.status == 2
    assert version.stdout == ""
    assert version.stderr == f"xsh: {flag} does not take arguments\n"
  }
  let invalid = test.run_xsh(ctx, source, xsh_args: ["--check"])?
  assert invalid.status == 2
  assert invalid.stderr == "xsh: unknown xsh option '--check'\n"
  let trace = test.run_xsh(ctx, source, xsh_args: ["--trace"])?
  assert trace.status == 2
  assert trace.stderr == "xsh: trace options moved to `xsht trace`; run `xsht trace SCRIPT [ARGS...]`\n"
}
