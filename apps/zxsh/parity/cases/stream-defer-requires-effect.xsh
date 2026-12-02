proc cleanup() [] -> Result[Unit] { Ok() }
stream rows() [] -> Stream[Int] { defer cleanup()?; yield 1 }
