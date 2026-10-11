# Local commands. CI (platform-checks.yml) runs the same targets.
.PHONY: test fmt validate tf-test policy-test

test: validate tf-test policy-test

fmt:
	terraform fmt -recursive

# Root config the site pipeline runs (backend skipped, nothing touches AWS).
validate:
	terraform init -backend=false -input=false >/dev/null && terraform validate

# Offline tests for the composite module (mocked AWS, no credentials).
tf-test:
	cd modules/microsite && terraform init -backend=false -input=false >/dev/null && terraform test

policy-test:
	conftest verify --policy policy
