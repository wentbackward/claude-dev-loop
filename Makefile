.PHONY: check lint test validate

check: ## Everything the plugin's own checks cover, in parts at the same time (DEV_LOOP_TEST_JOBS=1: in sequence)
	tests/run-parts.sh

validate: ## Validate the plugin and marketplace manifests, agents and skills
	claude plugin validate --strict .
	claude plugin validate --strict agents
	claude plugin validate --strict skills

lint: ## smoke.sh's sections in order, shellcheck the scripts, ruff the Python helpers
	tests/smoke.sh --list >/dev/null
	uvx --from shellcheck-py shellcheck -x scripts/*.sh scripts/lib/*.sh hooks/*.sh tests/*.sh tests/fake-gh tests/fake-browser
	uvx ruff check --select E,F,W,B hooks/guard-role.py scripts/lib/manifest_listener.py tests/fake-curl tests/guard-diff.py

test: ## Smoke and identity tests on throwaway repositories (no network)
	tests/run-parts.sh smoke identity
