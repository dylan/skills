actions := status link unlink validate
selected := $(wordlist 2,$(words $(MAKECMDGOALS)),$(MAKECMDGOALS))

ifneq ($(filter $(actions),$(selected)),)
$(error Use one action followed by skill names, e.g. make link deepen prove)
endif
ifneq ($(filter-out $(actions),$(firstword $(MAKECMDGOALS))),)
$(error Specify the action before the skill names)
endif

.PHONY: $(actions) $(selected)
# Treat trailing goals as data, never as shell commands.
export LOCAL_SKILL_NAMES := $(selected)
status link unlink:
	@python3 scripts/local_skills.py $@

validate:
	@python3 scripts/local_skills.py validate
ifeq ($(selected),)
	@python3 tests/local_skills_test.py
	@claude plugin validate . --strict
	@set -e; for dir in plugins/*/skills; do claude plugin validate "$$dir" --strict; done
endif

ifneq ($(selected),)
$(selected):
	@:
endif
