let r = retry [] { assert false }; match r { Err(x) => print x.message(); else => assert false }
