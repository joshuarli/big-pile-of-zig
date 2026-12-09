proc inspect() [fs, error] -> Result[Unit] {
  let and_root = fs.tempdir()?
  assert ! (false and and_root.close() is Err(_))
  let _ = and_root.exists(p".")
  let or_root = fs.tempdir()?
  assert true or or_root.close() is Err(_)
  let _ = or_root.exists(p".")
  let choice = fs.tempdir()?
  let _ = if false { choice.close() } else { Ok() }
  let _ = choice.exists(p".")
  let comprehension = fs.tempdir()?
  let _ = [comprehension.close() for _ in [1]]
  let _ = comprehension.exists(p".")
  let callback = fs.tempdir()?
  let _ = [1] |> map { callback.close() }
  let _ = callback.exists(p".")
  Ok()
}
print "checked"
