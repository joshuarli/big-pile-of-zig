proc reply(payload: Str) [error] -> Result[Str, Error] {
  let value = json.decode(payload)?
  if let Ok(failure) = json.get(value, ["error"]) {
    return Err(error.failure(failure.require()?))
  }
  Ok("ok")
}

proc main() [error] {
  print reply("{\"value\": 1}")?
  match reply("{\"error\": \"bad\"}") {
    Ok(_) => print "unexpected",
    Err(problem) => print f"{problem.message}",
  }
}
