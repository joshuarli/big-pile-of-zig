proc tail_env() [env, error] -> Result[Unit] {
  env ({PATH: [p"/b:c"]}) { print "body" }
}

proc tail_cd() [fs, env, error, io] -> Result[Unit] {
  cd (p"missing-dir") { print "body" }
}

proc tail_value() [env, error] -> Result[Str] {
  env ({MODE: "fast"}) { e"MODE"? }
}

proc tail_inferred() [env, error] {
  env ({PATH: [p"/x:y"]}) { print "body" }
}

match tail_env() {
  Ok(_) => print "ok"
  Err(error) => print $error.message
}
print ${tail_value()?}
let value = env ({MODE: "slow"}) { e"MODE"? }
match value {
  Ok(mode) => print $mode
  Err(error) => print $error.message
}
let missing = cd (p"missing-dir") { 1 }
match missing {
  Ok(n) => print $n
  Err(error) => print $error.message
}
match tail_inferred() {
  Ok(_) => print "ok"
  Err(error) => print $error.message
}
tail_cd()?
print "after"
