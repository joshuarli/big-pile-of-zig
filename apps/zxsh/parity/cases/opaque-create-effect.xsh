stream pull(source: Stream[Int]) -> Stream[Int] { yield @source }
proc forbidden(source: Stream[Int]) [] { let rows = pull(source) }
