let hex = rx"^0[xX](?:([0-9a-fA-F]+)(?:\.([0-9a-fA-F]*))?|\.([0-9a-fA-F]+))(?:[pP]([+-]?[0-9]+))?"
assert hex.captures("0xAf.2p-3s") == ["0xAf.2p-3", "Af", "2", "", "-3"]
assert hex.captures("0X.C") == ["0X.C", "", "", "C", ""]
assert hex.captures("0x") == []
print "interval captures"
