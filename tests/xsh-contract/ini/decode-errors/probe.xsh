test.error_kind(ini.decode("a = first\na = second\n"), "CodecError.DuplicateKey")
print "duplicate global DuplicateKey"
test.error_kind(ini.decode("[s]\na = first\na = second\n"), "CodecError.DuplicateKey")
print "duplicate section DuplicateKey"
test.error_kind(ini.decode("[s]\na = first\n[s]\na = second\n"), "CodecError.DuplicateKey")
print "repeated section DuplicateKey"
test.error_kind(ini.decode("server = global\n[server]\nhost = worker\n"), "CodecError.DuplicateKey")
print "name conflict DuplicateKey"
test.error_kind(ini.decode("[broken"), "CodecError.Syntax")
print "broken section Syntax"
test.error_kind(ini.decode("bare-key\n"), "CodecError.Syntax")
print "bare key Syntax"
test.error_kind(ini.decode("= value\n"), "CodecError.Syntax")
print "missing key Syntax"
