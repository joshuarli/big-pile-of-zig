let root = fs.tempdir()?.host_path()?
let output = fp"{root}/values.jsonl"
json.write_lines(output, [{b: 2, a: 1}, true, null])?
print (json.encode(output.read_text()?)?)
let opaque: Any = p"data"
test.error_kind(json.write_lines(output, [1, opaque]), "CodecError.UnsupportedValue")
assert output.read_text()? == "{\"a\":1,\"b\":2}\ntrue\nnull\n"
json.write_lines(output, [])?
assert output.read_text()? == ""
