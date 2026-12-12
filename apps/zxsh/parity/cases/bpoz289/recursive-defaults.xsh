proc descend(depth = 2, name = "top") [error] -> Result[Str] {
  return Ok(name) when depth == 0
  let child = descend(depth - 1, name + "!")?
  Ok(child)
}
print (descend()?)
