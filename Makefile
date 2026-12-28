include makefiles/docker.mk
include makefiles/user.mk
include makefiles/proxy.mk
include makefiles/base-stack.mk
include makefiles/backup.mk
include makefiles/vault.mk
include makefiles/maintenance.mk
include makefiles/hardening.mk
include makefiles/clamav.mk

# Makefile - Docker Installation Commands
.PHONY: help install-docker docker-info docker-test docker-cleanup

# Default environment
ENV ?= development
HOST ?= all

# Ansible options
ANSIBLE_OPTS ?= -i inventory/hosts.yml

help: ## Show this help message
	@echo 'Commands:'
	@awk 'BEGIN {FS = ":.*?## "} /^[a-zA-Z_-]+:.*?## / {printf "  %-20s %s\n", $$1, $$2}' $(MAKEFILE_LIST)
	@echo ''
	@echo 'Examples:'
	@echo '  make deploy STACK=media TARGET=home'
	@echo '  make deploy-proxy TARGET=home'
	@echo '  make secrets'
	@echo '  make install-docker ENV=home      (docker/user targets take the host as ENV)'

test-connection: ## Test connection to host
	@echo "Testing ansible connection to host: $(HOST)"
	ansible $(ENV) $(ANSIBLE_OPTS) -m ping

# Full Stack Deployment
initial-deploy:
	@echo "Deploying complete stack to $(ENV)..."
	$(MAKE) create-users ENV=$(ENV)
	$(MAKE) install-docker ENV=$(ENV)
	$(MAKE) deploy-proxy ENV=$(ENV)
