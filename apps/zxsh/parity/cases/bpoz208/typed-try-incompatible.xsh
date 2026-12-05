proc incompatible() [error] -> Result[Int] {
  let bad: Result[Int, Str] = Err("broken")
  bad?
}
