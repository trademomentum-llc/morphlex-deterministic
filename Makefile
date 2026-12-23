PYTHON ?= python3

.PHONY: test verify catalog ir codegen executables cli

test: verify

verify:
	$(PYTHON) test/verify.py

catalog:
	$(PYTHON) test/verify.py --list

ir:
	mkdir -p .build
	as -arch arm64 -o .build/jstar_ir_arm64.o jstar_ir_arm64.s
	ld -arch arm64 -o .build/jstar_ir_arm64 .build/jstar_ir_arm64.o -lSystem -syslibroot "$$(xcrun --sdk macosx --show-sdk-path)" -e _main

codegen:
	mkdir -p .build
	as -arch arm64 -o .build/jstar_codegen_arm64.o jstar_codegen_arm64.s
	ld -arch arm64 -o .build/jstar_codegen_arm64 .build/jstar_codegen_arm64.o -lSystem -syslibroot "$$(xcrun --sdk macosx --show-sdk-path)" -e _main
	as -arch arm64 -o .build/jstar_codegen_x86_64.o jstar_codegen_x86_64.s
	ld -arch arm64 -o .build/jstar_codegen_x86_64 .build/jstar_codegen_x86_64.o -lSystem -syslibroot "$$(xcrun --sdk macosx --show-sdk-path)" -e _main

executables:
	mkdir -p .build
	as -arch arm64 -o .build/jstar_macho_arm64.o jstar_macho_arm64.s
	ld -arch arm64 -o .build/jstar_macho_arm64 .build/jstar_macho_arm64.o -lSystem -syslibroot "$$(xcrun --sdk macosx --show-sdk-path)" -e _main
	as -arch arm64 -o .build/jstar_elf_x86_64.o jstar_elf_x86_64.s
	ld -arch arm64 -o .build/jstar_elf_x86_64 .build/jstar_elf_x86_64.o -lSystem -syslibroot "$$(xcrun --sdk macosx --show-sdk-path)" -e _main

cli:
	mkdir -p .build
	as -arch arm64 -o .build/jasterish.o jasterish.s
	ld -arch arm64 -o .build/jasterish .build/jasterish.o -lSystem -syslibroot "$$(xcrun --sdk macosx --show-sdk-path)" -e _main
