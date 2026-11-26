let table = toml.decode("[a]\nsize = 1\n[b]\nsize = 2\n")?
print json.encode(table)?
let toml_string = toml.decode("port = \"8080\"\n")?
test.error_kind(json.get(toml_string, ["port"])?.require(Int), "schema")
print "quoted port schema error"
