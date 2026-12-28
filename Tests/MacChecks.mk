include Makefile

.PHONY: check-mac
check-mac: $(LIB) | .build/compat.yaml
	swiftc $(SWIFT_FLAGS) $(filter-out Sources/App.swift,$(SOURCES)) Tests/MacChecks.swift $(LIB) -o .build/mac-checks
	.build/mac-checks
