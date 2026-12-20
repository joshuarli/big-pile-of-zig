for token in ["", "hi"] {
  let env_record = if token == "" { {} } else { {TERM: token} }
  print (json.encode(env_record)?)
}
