#!/usr/bin/env python3
"""Check microsite.yaml before Terraform sees it.

Runs the JSON schema, then the rules the schema cannot express: auth and
the deprecated api.auth agree, every operationId in the OpenAPI spec names
a function, every function is used by a route, and every handler file
exists. Static sites (no api) only need the schema.

Usage: python3 scripts/validate_manifest.py [site_root]
Needs: pip install pyyaml jsonschema
"""

import json
import sys
from pathlib import Path

import yaml
from jsonschema import Draft202012Validator

HTTP_METHODS = {"get", "put", "post", "delete", "patch", "head", "options"}


def main(root: Path) -> int:
    schema = json.loads((Path(__file__).parent.parent / "schema" / "microsite.schema.json").read_text())
    manifest = yaml.safe_load((root / "microsite.yaml").read_text())
    errors = [
        f"microsite.yaml: {'/'.join(map(str, e.absolute_path)) or '(root)'}: {e.message}"
        for e in Draft202012Validator(schema).iter_errors(manifest)
    ]
    if errors:
        return report(errors)

    legacy_auth = (manifest.get("api") or {}).get("auth", "none")
    if "auth" in manifest and legacy_auth != "none" and manifest["auth"] != legacy_auth:
        errors.append(f"microsite.yaml: auth is '{manifest['auth']}' but api.auth is '{legacy_auth}'; api.auth is deprecated, so remove it")

    if "api" not in manifest:
        return report(errors)

    spec_path = root / manifest["api"]["spec"]
    if not spec_path.is_file():
        return report([f"api.spec: {manifest['api']['spec']} does not exist"])
    spec = yaml.safe_load(spec_path.read_text())

    functions = {f["name"]: f for f in manifest["functions"]}
    operations = set()
    for path, item in (spec.get("paths") or {}).items():
        for method, op in item.items():
            if method not in HTTP_METHODS:
                continue
            op_id = (op or {}).get("operationId")
            if not op_id:
                errors.append(f"{spec_path.name}: {method.upper()} {path} has no operationId")
            elif op_id not in functions:
                errors.append(f"{spec_path.name}: {method.upper()} {path} uses operationId '{op_id}' but microsite.yaml has no function with that name")
            else:
                operations.add(op_id)

    for name, fn in functions.items():
        if name not in operations:
            errors.append(f"microsite.yaml: function '{name}' is not used by any route in {spec_path.name}")
        module = fn["handler"].rsplit(".", 1)[0]
        if not (root / f"{module}.js").is_file():
            errors.append(f"microsite.yaml: handler for '{name}' points at {module}.js, which does not exist")

    return report(errors)


def report(errors: list[str]) -> int:
    for e in errors:
        print(f"error: {e}", file=sys.stderr)
    if not errors:
        print("microsite.yaml OK")
    return 1 if errors else 0


if __name__ == "__main__":
    sys.exit(main(Path(sys.argv[1] if len(sys.argv) > 1 else ".").resolve()))
