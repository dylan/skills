.PHONY: status link unlink validate

status link unlink:
	@python3 scripts/local_skills.py $@

validate:
	@python3 scripts/local_skills.py validate
	@python3 tests/local_skills_test.py
	@claude plugin validate . --strict
	@set -e; for dir in plugins/*/skills; do claude plugin validate "$$dir" --strict; done
