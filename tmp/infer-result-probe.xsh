error Fault = Bad(message: Str)
pure failed(flag: Bool) { if flag { return Err(Fault.Bad("bad")) }; 1 }
