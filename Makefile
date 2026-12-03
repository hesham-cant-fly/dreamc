all: release

release:
	odin run build.odin -file -- release

debug:
	odin run build.odin -file -- debug

test:
	odin run build.odin -file -- test

.PHONY: release debug test all
