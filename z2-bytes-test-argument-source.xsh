test argv_source { |ctx|
  let result = test.run_script(ctx, "proc main(...words: List[Bytes]) { print words.len() }", args: ["word"])?
  print (result.status)
  print $result.stderr
}
