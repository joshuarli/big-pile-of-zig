error FetchError =
  Usage |
  Offline : Timeout |
  Rejected(url: Str, status: Int)

let failure: Result[Int] = Err(FetchError.Offline())
match failure { Err(e) => assert e.message == "FetchError.Offline"; Ok(_) => assert false }
