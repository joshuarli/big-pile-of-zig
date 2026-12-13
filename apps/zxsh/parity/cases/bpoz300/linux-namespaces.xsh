test namespace_platform_and_fake_errors { |ctx|
  guard system.uname()?.sysname == "Darwin" else {
    test.skip("macOS platform errors")
    return
  }
  test.error_kind(linux.namespaces(), "linux-unsupported")
  test.error_kind(linux.namespaces(1), "linux-unsupported")
  test.error_kind(linux.namespaces(null), "linux-unsupported")
  match linux.privileges() {
    Ok(_) => assert false, "privileges unexpectedly available"
    Err(e) => {
      test.error_kind(e, "linux-privileges")
      assert e.message == "Function not implemented (os error 78)"
    }
  }
  test.linux_fake(ctx, {})?
  test.error_kind(linux.namespaces(), "linux-fake-unsupported")
  test.error_kind(linux.namespaces(pid: 1), "linux-fake-unsupported")
  test.error_kind(linux.privileges(), "linux-privileges")
  let plan = process.command_argv("true", ["true"])
  test.error_kind(linux.run_in_namespaces(plan, unshare: ["bogus"]), "linux-fake-unsupported")
}
