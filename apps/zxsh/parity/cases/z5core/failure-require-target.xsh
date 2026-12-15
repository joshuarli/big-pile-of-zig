proc reply(payload: Str) [error] -> Result[Any, Error] {
  let value = json.decode(payload)?
  if let Ok(failure) = json.get(value, ["error"]) {
    return Err(error.failure(failure.require()?))
  }
  Ok(value)
}
match reply("{\"error\": \"boom\"}") {
  Ok(_) => print "ok"
  Err(e) => print "failed: ${e.message}"
}
match reply("{\"x\": 1}") {
  Ok(_) => print "ok"
  Err(e) => print "failed: ${e.message}"
}
match reply("{\"error\": 7}") {
  Ok(_) => print "ok"
  Err(e) => print "failed: ${e.message}"
}
