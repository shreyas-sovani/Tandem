.PHONY: build test ci lint typecheck fmt

build:
	pnpm -r --if-present build
	@if [ -f contracts/foundry.toml ]; then forge build --root contracts; fi

test:
	pnpm -r --if-present test
	@if [ -f contracts/foundry.toml ]; then forge test --root contracts; fi

lint:
	pnpm lint

typecheck:
	pnpm -r typecheck

fmt:
	pnpm format:check
	@if [ -f contracts/foundry.toml ]; then forge fmt --check --root contracts; fi

# Local stand-in for .github/workflows/ci.yml (completed in W0-4).
ci: lint typecheck test fmt
	pnpm -r --if-present build
	@if [ -f contracts/foundry.toml ]; then forge build --sizes --root contracts; fi
