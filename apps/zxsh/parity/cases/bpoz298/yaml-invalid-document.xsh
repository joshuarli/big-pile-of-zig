test.error_kind(yaml.decode("--- 1\n--- [broken"), "CodecError.Syntax")
