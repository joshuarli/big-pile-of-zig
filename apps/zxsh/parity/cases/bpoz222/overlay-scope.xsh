let value = "child value"
env ({SPAWN_TEST: "scope"}) {
  let h = spawn run SPAWN_TEST=$value SPAWN_OTHER=extra /bin/sh -c "printf \"%s:%s:%s\\n\" \"\$SPAWN_TEST\" \"\$SPAWN_OTHER\" \"\$#\"" ?
  let _ = wait h?
  run /usr/bin/printenv SPAWN_TEST
}
