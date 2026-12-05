let escaped = within 1s {
  let child = spawn run sleep 1 ?
  [child]
}
print (escaped is Ok(_))
