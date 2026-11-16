.PHONY: build test ci lint typecheck fmt

build:
	forge build --root contracts
	pnpm -r --if-present build

test:
	forge test --root contracts
	pnpm -r --if-present test

lint:
	pnpm lint

typecheck:
	pnpm -r typecheck

fmt:
	forge fmt --check --root contracts
	pnpm format:check

# Same checks as .github/workflows/ci.yml.
ci:
	forge fmt --check --root contracts
	forge build --sizes --root contracts
	forge test --root contracts
	pnpm install --frozen-lockfile
	pnpm lint
	pnpm -r typecheck
	pnpm -r test
	pnpm --filter web build
	pnpm abi:sync
	git diff --exit-code -- packages/sdk/src/abi
	@if git ls-files | grep -E '(^|/)\.env$$'; then echo "tracked .env file"; exit 1; fi
	@echo "make ci ok"
