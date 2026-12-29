test foo { var x = [@[], @[]]; assert x == []; x += ["a"]; assert x[0]=="a" }
