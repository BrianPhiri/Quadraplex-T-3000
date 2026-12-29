# Ansible Vault Helpers + Git Hook Installer
#
# All secrets live in one file, inventory/group_vars/all/vault.yml (loaded for every
# playbook). `make secrets` edits it. The helpers below still find any file named
# vault.yml, so a stray one is caught by vault-status and the pre-commit hook.

VAULT_PASSWORD_FILE ?= .vault_password
VAULT_FILES := $(shell find . -path './.git' -prune -o -name 'vault.yml' -print)
SECRETS_FILE := inventory/group_vars/all/vault.yml

# Color output
BLUE := \033[36m
GREEN := \033[32m
YELLOW := \033[33m
RED := \033[31m
RESET := \033[0m

.PHONY: vault-status
vault-status: ## Show encrypted/plaintext status of every vault.yml in the repo
	@for f in $(VAULT_FILES); do \
		first_line=$$(head -n1 "$$f"); \
		case "$$first_line" in \
			'$$ANSIBLE_VAULT'*) echo "$(GREEN)encrypted$(RESET)   $$f" ;; \
			*) echo "$(RED)PLAINTEXT$(RESET)   $$f" ;; \
		esac; \
	done

.PHONY: vault-encrypt
vault-encrypt: ## Encrypt every vault.yml in the repo that isn't already encrypted
	@for f in $(VAULT_FILES); do \
		first_line=$$(head -n1 "$$f"); \
		case "$$first_line" in \
			'$$ANSIBLE_VAULT'*) echo "$(BLUE)Already encrypted:$(RESET) $$f" ;; \
			*) echo "$(GREEN)Encrypting:$(RESET) $$f"; \
			   ansible-vault encrypt --vault-password-file $(VAULT_PASSWORD_FILE) --encrypt-vault-id default "$$f" ;; \
		esac; \
	done

.PHONY: vault-decrypt
vault-decrypt: ## Decrypt every vault.yml in the repo for local editing (DO NOT commit while decrypted)
	@echo "$(YELLOW)Decrypting all vault files for local editing.$(RESET)"
	@echo "$(YELLOW)Run 'make vault-encrypt' before committing - the pre-commit hook (make install-hooks) also catches this.$(RESET)"
	@for f in $(VAULT_FILES); do \
		first_line=$$(head -n1 "$$f"); \
		case "$$first_line" in \
			'$$ANSIBLE_VAULT'*) echo "$(GREEN)Decrypting:$(RESET) $$f"; \
			   ansible-vault decrypt --vault-password-file $(VAULT_PASSWORD_FILE) "$$f" ;; \
			*) echo "$(BLUE)Already decrypted:$(RESET) $$f" ;; \
		esac; \
	done

.PHONY: secrets
secrets: ## Edit all secrets (inventory/group_vars/all/vault.yml) in $EDITOR, decrypt/encrypt handled
	ansible-vault edit --vault-password-file $(VAULT_PASSWORD_FILE) "$(SECRETS_FILE)"

.PHONY: vault-edit
vault-edit: ## Edit a vault file in $EDITOR (FILE=path, default: the secrets file)
	ansible-vault edit --vault-password-file $(VAULT_PASSWORD_FILE) "$(or $(FILE),$(SECRETS_FILE))"

.PHONY: install-hooks
install-hooks: ## Install this repo's git hooks (auto-encrypts vault.yml files before they're committed)
	git config core.hooksPath .githooks
	chmod +x .githooks/*
	@echo "$(GREEN)✓ Git hooks installed$(RESET) (core.hooksPath=.githooks)"
	@echo "  Every clone of this repo needs to run 'make install-hooks' once - it's a local git config, not something git tracks on its own."
