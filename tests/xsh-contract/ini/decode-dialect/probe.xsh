let config = ini.decode("""Host = first
host = second
port = 8080
truth = true
quoted = "  value ; # quoted  "
inline = plain ; comment
hash = plain # comment
semicolon = one;two
color = #ff0000
[Section]
Name = 'worker'
[Section]
Jobs = 2
""")?
print json.encode(config)?
let host_upper = json.get(config, ["Host"])?.require(Str)?
let host_lower = json.get(config, ["host"])?.require(Str)?
print $host_upper
print $host_lower
assert json.get(config, ["section"], null) == null
print "case-sensitive"
