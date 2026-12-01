const DEFAULTS: List[UInt] = [2, 0]
cli main(values: List[UInt] = DEFAULTS) with {parameters: {values: {min: 1}}} {}
