proc foo(flag: Bool) -> Result[Int, Error] {
 if flag { Ok(3)? }
 Ok(2)
}
