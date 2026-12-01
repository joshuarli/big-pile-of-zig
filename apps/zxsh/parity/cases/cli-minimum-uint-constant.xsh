const DEFAULTS: List[UInt] = [2, 3]
cli main(values: List[UInt] = DEFAULTS) with {parameters: {values: {min: 1}}} { let count = values.len(); print $count }
