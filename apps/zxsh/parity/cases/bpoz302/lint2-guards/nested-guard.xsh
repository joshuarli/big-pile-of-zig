error AppError = Failed(message: Str)

proc validate(argv: List[Str]) [] -> Result[Unit] {
  return Err(AppError.Failed("too many")) when argv.len() > 4

  if argv.len() > 3 {
    return Err(AppError.Failed("this message is long enough that the one-line guard passes the column cap"))
  }

  for arg in argv {
    return Err(AppError.Failed("empty")) when arg == ""

    for part in arg.split(",") {
      return Err(AppError.Failed("empty part")) when part == ""
    }
  }
}
