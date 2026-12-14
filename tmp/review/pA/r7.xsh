proc good() -> Result[Map[Int]] { return Ok({first: 4}) }
for {key, value} in good() { print $key $value }
