error E = fail
let a = [1] |> map { |x| Err(.fail("x")) }
