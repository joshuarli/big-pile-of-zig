error First = Missing
error Second = Missing
pure incoming() -> Result[Str, First] { Err(First.Missing()) }
pure widened() -> Result[Str?, Second] { return incoming() }
