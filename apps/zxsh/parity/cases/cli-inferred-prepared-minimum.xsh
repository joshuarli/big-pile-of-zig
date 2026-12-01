const defaults = {values: [3, 0]}
cli main(values = defaults.values) with {parameters: {values: {min: 1}}} {}
