let file = p"effects/app.ini"
ini.write(file, {Global: "root", server: {Host: "example.test"}})
print json.encode(ini.read(file)?)?
test.error_kind(ini.write(file, {Global: "again"}, overwrite: false), "ini-write")
test.error_kind(ini.write(file, {Global: 1}, overwrite: false), "CodecError.UnsupportedValue")
print "write guard"
assert ini.read(file)?.Global == "root"
ini.write(file, {Global: "replaced"})
print json.encode(ini.read(file)?)?
