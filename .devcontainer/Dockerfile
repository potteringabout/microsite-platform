# Dev image for microsite-platform and microsite-template.
# Versions follow the pipeline (.github/workflows/microsite.yml).
FROM mcr.microsoft.com/devcontainers/javascript-node:22-bookworm

ARG TERRAFORM_VERSION=1.16.5
ARG CONFTEST_VERSION=0.62.0

# make, zip: template Makefile. python3 + yaml + jsonschema: validate_manifest.py.
RUN apt-get update \
 && DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends \
      make zip unzip curl ca-certificates \
      python3 python3-yaml python3-jsonschema \
 && rm -rf /var/lib/apt/lists/*

RUN set -eux; \
    case "$(dpkg --print-architecture)" in \
      amd64) TF_ARCH=amd64; CT_ARCH=x86_64 ;; \
      arm64) TF_ARCH=arm64; CT_ARCH=arm64 ;; \
      *) echo "unsupported arch" >&2; exit 1 ;; \
    esac; \
    curl -fsSL -o /tmp/tf.zip "https://releases.hashicorp.com/terraform/${TERRAFORM_VERSION}/terraform_${TERRAFORM_VERSION}_linux_${TF_ARCH}.zip"; \
    unzip -o /tmp/tf.zip terraform -d /usr/local/bin; \
    curl -fsSL "https://github.com/open-policy-agent/conftest/releases/download/v${CONFTEST_VERSION}/conftest_${CONFTEST_VERSION}_Linux_${CT_ARCH}.tar.gz" \
      | tar xz -C /usr/local/bin conftest; \
    rm /tmp/tf.zip; \
    terraform version; conftest --version
