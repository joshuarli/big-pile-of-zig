error.fail("outer")?
defer { error.fail("inner")? }
