.PHONY: check lint format test test-unit test-integration test-terminal test-security test-install bench

check:
	$(MAKE) --keep-going lint test

lint:
	./scripts/lint.sh

format:
	./scripts/format.sh

test:
	./scripts/test.sh

bench:
	./scripts/bench.sh

test-unit test-integration test-terminal test-security test-install: test-%:
	./scripts/test.sh $*
