proc build(inputs: List[Str]) [process, error] -> Result[List[Str]] {
  var outputs: List[Str] = []
  for item in inputs {
    continue when (run.status /bin/echo @outputs).success == true
    outputs = outputs.push(item)
  }
  Ok(outputs)
}
