# Local commands. CI runs the same targets.
.PHONY: install validate test build package dev tf-test

install:
	cd web && npm ci
	cd api && npm ci

validate:
	python3 platform/scripts/validate_manifest.py .

test: validate
	cd api && npm test

build:
	cd web && npm run build

# Lambda zip: the api/ folder, so handlers resolve as api/src/<file>.handler
package:
	rm -rf build && mkdir -p build
	cd api && npm ci --omit=dev
	zip -qr build/api.zip api/package.json api/src $$( [ -d api/node_modules ] && echo api/node_modules )

dev:
	cd web && npm run dev

# Offline tests for the platform module (mocked AWS, no credentials).
tf-test:
	cd platform/modules/microsite && terraform init -backend=false -input=false >/dev/null && terraform test
