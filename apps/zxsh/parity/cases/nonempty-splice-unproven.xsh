pure f(items: NonEmpty[Path]) -> Int { 1 }
pure rejected(values: List[Path]) -> Int { f([@values]) }
