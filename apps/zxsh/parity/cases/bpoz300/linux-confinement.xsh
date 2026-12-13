test confinement_refuses_before_spawning_on_macos { |ctx|
  guard system.uname()?.sysname == "Darwin" else {
    test.skip("macOS platform errors")
    return
  }
  let plan = process.command_argv("true", ["true"])
  test.error_kind(linux.run_confined(plan, read: [p"/"]), "unsupported-platform")
  let root = fs.open_root(p".")?
  defer root.close()
  test.error_kind(linux.run_confined(plan, read: [root], write: []), "unsupported-platform")
  let mixed: List[Union[Path, FsRoot]] = [p"/", root]
  test.error_kind(linux.run_confined(plan, read: mixed), "unsupported-platform")
  test.linux_fake(ctx, {})?
  test.error_kind(linux.run_confined(plan, read: [root]), "linux-fake-unsupported")
}
