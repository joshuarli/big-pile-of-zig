let root = fs.tempdir()?.host_path()?
let f = fp"{root}/a.ini"
ini.write(f, {Global: "root", s: {k: "v"}})?
print (ini.read(f)?.Global == "root")
print (ini.read(f)?.Global.require(Str)?)
print (json.encode(ini.read(f)?.s)?)
