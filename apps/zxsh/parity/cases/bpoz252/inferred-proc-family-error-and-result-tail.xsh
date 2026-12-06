error TarError = Invalid | Short

proc write_out(data: Bytes, quiet: Bool) [io, error] {
  if quiet {
    return
  }
  print ${data.len()}
  Ok()
}

proc create(members: List[Str]) [io, error] {
  if members.is_empty() { return Err(TarError.Invalid("empty member list")) }
  write_out(b"abc", false)
}

proc check(n: Int) [io, error] {
  if n == 0 { return Err(TarError.Short("short read")) }
  Ok()
}

proc later(n: Int) [io, error] {
  if n > 1 { return write_out(b"later", false) }
  if n == 0 { return Err(TarError.Invalid("zero")) }
  Ok()
}

proc execute(mode: Str) [io, error] -> Result[Unit] {
  match mode {
    "create" => create(["a"])
    "check" => check(1)
    else => create([])
  }
}

execute("create")?
execute("check")?
match execute("x") {
  Ok(_) => print "ok"
  Err(failure) => print "failed: ${failure.message}"
}
for n in [0, 1, 2] {
  match later(n) {
    Ok(_) => print "later ok ${n}"
    Err(failure) => print "later failed: ${failure.message}"
  }
}
match check(0) {
  Ok(_) => print "ok"
  Err(failure) => print "check failed: ${failure.message}"
}
