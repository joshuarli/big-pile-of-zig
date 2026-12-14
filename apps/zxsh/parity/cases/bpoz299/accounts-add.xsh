if args.is_empty() {
  tempdir work {
    let groups = fp"{work}/group"
    let users = fp"{work}/passwd"
    let shadows = fp"{work}/shadow"
    groups.write("root:x:0:")?
    users.write("root:x:0:0:root:/root:/bin/sh")?
    shadows.write("root:*:0:0:99999:7:::", mode: 384)?
    let executable = applet.current_exe()?
    let source = process.script_path()?
    let command = process.command_argv(executable, [executable, source, "child"], env: {XSH_GROUP_FILE: groups, XSH_PASSWD_FILE: users, XSH_SHADOW_FILE: shadows})
    assert process.run(command)?.exited_with(0)
    print (groups.read_text()?)
    print (users.read_text()?)
    print (shadows.read_text()?)
  }
} else {
  if ! applet.test_host() { exit 4 }
  let builders = group.add("builders")?
  let demo = user.add("demo", uid: 2000, gid: builders.gid, gecos: "Demo User")?
  print (builders.name) (builders.gid) (builders.members.len())
  print (demo.name) (demo.uid) (demo.gid) (demo.home) (demo.shell)
  if let Err(failure) = group.add("builders") { print (failure.message) }
  if let Err(failure) = user.add("-bad") { print (failure.message) }
  if let Err(failure) = user.add("bad", home: p"/bad:home") { print (failure.message) }
  if let Err(failure) = group.add("bad", gid: -1) { print (failure.message) }
}
