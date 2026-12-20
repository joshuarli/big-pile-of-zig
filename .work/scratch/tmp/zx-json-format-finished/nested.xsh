enum Choice { Run(n: Int), Skip }
proc show(n: Int) { print $n }
proc render(choice: Choice, r: Result[Int]) [error, io] {
  match choice {
    Run(v) => match r {
      Ok(n) => show(n + v)
      Err(_) => {
        eprint "failed"
        show(0)
      }
    }
    Skip => { show(1) }
  }
}
render(Run(2), Ok(7))
