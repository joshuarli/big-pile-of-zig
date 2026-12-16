proc build(inputs: List[Str]) [process, error] -> Result[List[Str]] {
  var outputs: List[Str] = []
  for item in inputs {
    outputs = outputs.push(
      try {
        let retried = retry [] {
          let loop_result = loop {
            let command_output = run.text /bin/echo @outputs ?
            break command_output + item
          }
          loop_result
        }?
        retried
      }?
    )
  }
  Ok(outputs)
}
