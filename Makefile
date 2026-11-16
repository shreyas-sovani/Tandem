.PHONY: build test ci lint typecheck fmt deploy-config deploy-token deploy-hub deploy-spoke configure-spoke fund-spoke-reserve register-spokes seed-liquidity lock-registry write-deployments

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

# D-1 scripts. Not part of `make ci`. Export env from .env.example first.
# Spoke targets need RPC_URL. Lasna targets need LASNA_RPC_URL.
FORGE_OPS = forge --root contracts --out out-ops --cache-path cache-ops

deploy-config:
	$(FORGE_OPS) script script/Config.s.sol:Config --non-interactive

deploy-token:
	$(FORGE_OPS) script script/DeployToken.s.sol:DeployToken --rpc-url $(RPC_URL) --broadcast --non-interactive

deploy-hub:
	$(FORGE_OPS) script script/DeployHub.s.sol:DeployHub --rpc-url $(LASNA_RPC_URL) --broadcast --non-interactive

deploy-spoke:
	$(FORGE_OPS) script script/DeploySpoke.s.sol:DeploySpoke --rpc-url $(RPC_URL) --broadcast --non-interactive

configure-spoke:
	$(FORGE_OPS) script script/ConfigureSpoke.s.sol:ConfigureSpoke --rpc-url $(RPC_URL) --broadcast --non-interactive

fund-spoke-reserve:
	cast send $(CALLBACK_PROXY) "depositTo(address)" $(SPOKE) --value $(SPOKE_CALLBACK_RESERVE_WEI)wei --rpc-url $(RPC_URL) --private-key $(DEPLOYER_PRIVATE_KEY)

register-spokes:
	$(FORGE_OPS) script script/RegisterSpokes.s.sol:RegisterSpokes --rpc-url $(LASNA_RPC_URL) --broadcast --non-interactive

seed-liquidity:
	$(FORGE_OPS) script script/SeedLiquidity.s.sol:SeedLiquidity --rpc-url $(RPC_URL) --broadcast --non-interactive

lock-registry:
	$(FORGE_OPS) script script/LockRegistry.s.sol:LockRegistry --rpc-url $(LASNA_RPC_URL) --broadcast --non-interactive

write-deployments:
	$(FORGE_OPS) script script/WriteDeployments.s.sol:WriteDeployments --non-interactive
