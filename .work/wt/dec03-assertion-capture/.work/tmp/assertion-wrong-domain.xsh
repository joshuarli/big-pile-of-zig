error Different = Bad
pure fail_assertion() -> Result[Unit, Different] { try { assert false } }
