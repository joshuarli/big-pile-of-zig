proc local() [process] {
  let result = retry [] { run false }
  print (result is Err(_))
}
local()
