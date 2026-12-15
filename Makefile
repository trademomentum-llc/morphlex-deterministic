PYTHON ?= python3

.PHONY: test verify catalog

test: verify

verify:
	$(PYTHON) test/verify.py

catalog:
	$(PYTHON) test/verify.py --list
