error CombineError = Stop(item: Int)
stream rows() [] -> Stream[Int] { yield 1 }
proc choose(flag: Bool) [] -> Result[Stream[Int], CombineError] {
  if flag { Err(CombineError.Stop(2)) } else { rows() }
}
let _ = choose(true)
