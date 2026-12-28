# Ansible stack deployment
# Usage: make deploy STACK=media TARGET=home

# Configuration
ANSIBLE_DIR := .
INVENTORY := $(ANSIBLE_DIR)/inventory/hosts.yml
PLAYBOOKS_DIR := $(ANSIBLE_DIR)/playbooks
VARS_DIR := $(ANSIBLE_DIR)/vars
STACKS_DIR := $(VARS_DIR)/stacks

# Default values
STACK ?=
TARGET ?=
TAGS ?=
SKIP_TAGS ?=
SERIAL ?= 1
CHECK ?= false
VERBOSE ?=
DOMAIN ?=
SUBDOMAIN ?=

# Color output
BLUE := \033[36m
GREEN := \033[32m
YELLOW := \033[33m
RED := \033[31m
RESET := \033[0m

# Available stacks (auto-discovered from vars/stacks directory)
AVAILABLE_STACKS := $(patsubst $(STACKS_DIR)/%/,%,$(sort $(dir $(wildcard $(STACKS_DIR)/*/))))

# Build ansible-playbook command
ANSIBLE_CMD := LC_ALL=C.UTF-8 ansible-playbook -i $(INVENTORY)

# Add optional flags
ifdef TAGS
	ANSIBLE_CMD += --tags "$(TAGS)"
endif
ifdef SKIP_TAGS
	ANSIBLE_CMD += --skip-tags "$(SKIP_TAGS)"
endif
ifdef VERBOSE
	ANSIBLE_CMD += -$(VERBOSE)
endif
ifeq ($(CHECK),true)
	ANSIBLE_CMD += --check --diff
endif

# Extra vars
EXTRA_VARS := stack_type=$(STACK) deploy_serial=$(SERIAL)
ifdef TARGET
	EXTRA_VARS += target_hosts=$(TARGET)
endif
ifdef DOMAIN
	EXTRA_VARS += my_domain=$(DOMAIN)
endif
ifdef SUBDOMAIN
	EXTRA_VARS += subdomain=$(SUBDOMAIN)
endif

#
# Main Deployment Targets
#

.PHONY: deploy
deploy: validate-stack validate-target ## Deploy a stack (STACK=name TARGET=host)
	@echo "$(GREEN)═══════════════════════════════════════$(RESET)"
	@echo "$(GREEN)Deploying Stack$(RESET)"
	@echo "$(GREEN)═══════════════════════════════════════$(RESET)"
	@echo "$(BLUE)Stack:$(RESET)       $(STACK)"
	@echo "$(BLUE)Target:$(RESET)      $(TARGET)"
	@echo "$(BLUE)Serial:$(RESET)      $(SERIAL)"
	@[ -n "$(TAGS)" ] && echo "$(BLUE)Tags:$(RESET)        $(TAGS)" || true
	@echo "$(GREEN)═══════════════════════════════════════$(RESET)"
	@$(ANSIBLE_CMD) \
		--extra-vars "$(EXTRA_VARS)" \
		$(PLAYBOOKS_DIR)/deploy-stack.yml

.PHONY: dry-run
dry-run: ## Dry run deployment (STACK=name TARGET=host)
	@$(MAKE) deploy CHECK=true

.PHONY: deploy-all
deploy-all: validate-stack ## Deploy stack to all hosts in target group
	@echo "$(YELLOW)Warning: Deploying to ALL hosts in target group$(RESET)"
	@read -p "Continue? [y/N] " -n 1 -r; \
	echo; \
	if [[ $$REPLY =~ ^[Yy]$$ ]]; then \
		$(MAKE) deploy; \
	else \
		echo "$(RED)Deployment cancelled$(RESET)"; \
	fi

#
# Stack Management Targets
#

.PHONY: status
status: validate-target require-stack-path ## Check stack status (STACK=name TARGET=host)
	@echo "$(BLUE)Checking status of $(STACK) on $(TARGET)...$(RESET)"
	@ansible $(TARGET) -i $(INVENTORY) -m shell \
		-a "cd $(STACK_PATH) && docker compose ps 2>/dev/null || docker-compose ps"

.PHONY: logs
logs: validate-target require-stack-path ## View stack logs (STACK=name TARGET=host [SERVICE=svc TAIL=50])
	@echo "$(BLUE)Fetching logs for $(STACK) on $(TARGET)...$(RESET)"
	@ansible $(TARGET) -i $(INVENTORY) -m shell \
		-a "cd $(STACK_PATH) && docker compose logs --tail=$(or $(TAIL),50) $(SERVICE) 2>/dev/null || docker-compose logs --tail=$(or $(TAIL),50) $(SERVICE)"

.PHONY: restart
restart: validate-target require-stack-path ## Restart stack (STACK=name TARGET=host [SERVICE=svc])
	@echo "$(YELLOW)Restarting $(STACK) on $(TARGET)...$(RESET)"
	@ansible $(TARGET) -i $(INVENTORY) -m shell \
		-a "cd $(STACK_PATH) && docker compose restart $(SERVICE) 2>/dev/null || docker-compose restart $(SERVICE)"

.PHONY: stop
stop: validate-target require-stack-path ## Stop stack (STACK=name TARGET=host)
	@echo "$(YELLOW)Stopping $(STACK) on $(TARGET)...$(RESET)"
	@ansible $(TARGET) -i $(INVENTORY) -m shell \
		-a "cd $(STACK_PATH) && docker compose stop 2>/dev/null || docker-compose stop"

.PHONY: start
start: validate-target require-stack-path ## Start stack (STACK=name TARGET=host)
	@echo "$(GREEN)Starting $(STACK) on $(TARGET)...$(RESET)"
	@ansible $(TARGET) -i $(INVENTORY) -m shell \
		-a "cd $(STACK_PATH) && docker compose start 2>/dev/null || docker-compose start"

.PHONY: down
down: validate-target require-stack-path ## Stop and remove stack (STACK=name TARGET=host)
	@echo "$(RED)Warning: This will stop and remove all containers for $(STACK)$(RESET)"
	@read -p "Continue? [y/N] " -n 1 -r; \
	echo; \
	if [[ $$REPLY =~ ^[Yy]$$ ]]; then \
		ansible $(TARGET) -i $(INVENTORY) -m shell \
			-a "cd $(STACK_PATH) && docker compose down 2>/dev/null || docker-compose down"; \
	else \
		echo "$(RED)Operation cancelled$(RESET)"; \
	fi

.PHONY: pull
pull: validate-target require-stack-path ## Pull latest images (STACK=name TARGET=host)
	@echo "$(BLUE)Pulling images for $(STACK) on $(TARGET)...$(RESET)"
	@ansible $(TARGET) -i $(INVENTORY) -m shell \
		-a "cd $(STACK_PATH) && docker compose pull 2>/dev/null || docker-compose pull"

.PHONY: update
update: pull deploy ## Pull images and redeploy (STACK=name TARGET=host)

#
# Utility Targets
#

.PHONY: list-stacks
list-stacks: ## List all available stacks
	@echo "$(GREEN)Available Stacks:$(RESET)"
	@for stack in $(AVAILABLE_STACKS); do echo "  $$stack"; done

.PHONY: list-hosts
list-hosts: ## List all inventory hosts and groups
	@echo "$(GREEN)Inventory Hosts:$(RESET)"
	@ansible-inventory -i $(INVENTORY) --graph

.PHONY: show-config
show-config: validate-stack ## Show stack configuration (STACK=name)
	@echo "$(BLUE)$(STACKS_DIR)/$(STACK)/base.yml$(RESET)"
	@cat $(STACKS_DIR)/$(STACK)/base.yml

.PHONY: ping
ping: ## Ping hosts (TARGET=host_pattern)
	@ansible $(or $(TARGET),all) -i $(INVENTORY) -m ping

.PHONY: facts
facts: validate-target ## Gather facts from target (TARGET=host)
	@ansible $(TARGET) -i $(INVENTORY) -m setup

.PHONY: check-syntax
check-syntax: ## Check playbook syntax (stack + proxy playbooks)
	@echo "$(BLUE)Checking stack playbook syntax...$(RESET)"
	@for s in $(AVAILABLE_STACKS); do \
		ansible-playbook -i $(INVENTORY) --syntax-check -e target_hosts=all -e stack_type=$$s $(PLAYBOOKS_DIR)/deploy-stack.yml || exit 1; \
	done
	@echo "$(BLUE)Checking proxy playbook syntax...$(RESET)"
	@ansible-playbook -i $(INVENTORY) --syntax-check -e target_hosts=all $(PLAYBOOKS_DIR)/deploy-proxy.yml
	@echo "$(GREEN)✓ All syntax checks passed$(RESET)"

.PHONY: init-stack
init-stack: ## Initialize new stack structure (STACK=name)
	@if [ -z "$(STACK)" ]; then \
		echo "$(RED)Error: STACK parameter required$(RESET)"; \
		echo "Usage: make init-stack STACK=mystack"; \
		exit 1; \
	fi
	@echo "$(GREEN)Creating stack structure for: $(STACK)$(RESET)"
	@mkdir -p $(STACKS_DIR)/$(STACK)
	@echo "---\n# Base configuration for $(STACK) stack\n$(STACK)_stack_base_path: \"/opt/$(STACK)\"\n\n$(STACK)_stack:\n  base_path: \"{{ $(STACK)_stack_base_path }}\"\n  # Add your base configuration here\n\n$(STACK)_services:\n  # Add your services here" > $(STACKS_DIR)/$(STACK)/base.yml
	@echo "$(GREEN)✓ Created $(STACKS_DIR)/$(STACK)/base.yml$(RESET)"

#
# Validation Helpers
#

.PHONY: validate-stack
validate-stack:
	@if [ -z "$(STACK)" ]; then \
		echo "$(RED)Error: STACK parameter required$(RESET)"; \
		echo "Usage: make deploy STACK=media TARGET=home"; \
		echo ""; \
		echo "Available stacks:"; \
		for stack in $(AVAILABLE_STACKS); do echo "  - $$stack"; done; \
		exit 1; \
	fi
	@if [ ! -d "$(STACKS_DIR)/$(STACK)" ]; then \
		echo "$(RED)Error: Stack '$(STACK)' not found$(RESET)"; \
		echo "Expected directory: $(STACKS_DIR)/$(STACK)"; \
		echo ""; \
		echo "Available stacks:"; \
		for stack in $(AVAILABLE_STACKS); do echo "  - $$stack"; done; \
		exit 1; \
	fi
	@if [ ! -f "$(STACKS_DIR)/$(STACK)/base.yml" ]; then \
		echo "$(RED)Error: base.yml not found for stack '$(STACK)'$(RESET)"; \
		exit 1; \
	fi

.PHONY: validate-target
validate-target:
	@if [ -z "$(TARGET)" ]; then \
		echo "$(RED)Error: TARGET parameter required$(RESET)"; \
		echo "Usage: make status STACK=media TARGET=media_host"; \
		echo ""; \
		echo "Run 'make list-hosts' to see available hosts"; \
		exit 1; \
	fi

.PHONY: require-stack-path
require-stack-path:
	@if [ -z "$(STACK)" ]; then \
		echo "$(RED)Error: STACK parameter required$(RESET)"; \
		exit 1; \
	fi
	$(eval STACK_PATH := $(shell grep -h "$(STACK)_stack_base_path:" $(STACKS_DIR)/$(STACK)/*.yml 2>/dev/null | head -1 | cut -d'"' -f2))
	@if [ -z "$(STACK_PATH)" ]; then \
		echo "$(RED)Error: Could not determine stack path from vars$(RESET)"; \
		echo "Make sure $(STACK)_stack_base_path is defined in your stack vars"; \
		exit 1; \
	fi

.DEFAULT_GOAL := help
