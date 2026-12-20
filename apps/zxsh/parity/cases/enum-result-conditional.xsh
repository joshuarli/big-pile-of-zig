enum Route: Str { East = "east", West = "west" }
pure stored(text: Str) -> Result[Route, Error] {
  let found = json.get(json.decode(text)?, ["route"], null)
  if found == null { Ok(.East) } else { found.require(Str)?.require() }
}
print (stored("{}")?)
print (stored("{\"route\":\"west\"}")?)
match stored("{\"route\":\"north\"}") {
  Err(_) => print "invalid"
  Ok(_) => assert false
}
