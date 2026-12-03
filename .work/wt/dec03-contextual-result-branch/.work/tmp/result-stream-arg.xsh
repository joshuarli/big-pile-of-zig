error CombineError = Stop(item: Int)
stream rows() [] -> Stream[Int] { yield 1 }
proc choose(input: Stream[Int], flag: Bool) [] -> Result[Stream[Int], CombineError] {
  if flag { Err(CombineError.Stop(2)) } else { input }
}
let _ = choose(rows(), true)
