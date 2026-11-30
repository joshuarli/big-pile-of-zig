var x: Union[Int, Str]? = "ready"
if x != null { if x is Str { x = null; let y: Union[Int, Str] = x } }
