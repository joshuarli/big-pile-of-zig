pure rejected(code: Int, kind: Str, text: Str) -> Str { kind }
proc apply(file: Path, output: Str) -> Result[Str] {
  if true {
    guard let _ = file.write_atomic(output) else { |problem|
      return Ok(rejected(1, "catalog_error", problem.message))
    }
  }
  Ok("ok")
}
tempdir dir {
  print (apply(fp"{dir}/file", "saved")?)
  print (apply(fp"{dir}/absent/file", "missing")?)
  assert fp"{dir}/file".read_text()? == "saved"
}?
