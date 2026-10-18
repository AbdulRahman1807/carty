.DEFAULT_GOAL := help

.PHONY: help dev prod clear-nodemodules stop-containers dev-containers prod-containers

help: ## Show this help message
	@echo "Usage: make <target>"
	@echo ""
	@grep -E '^[a-zA-Z_-]+:.*?## ' $(MAKEFILE_LIST) | \
	awk 'BEGIN {FS = ":.*?## "}; {printf "  \033[36m%-18s\033[0m %s\n", $$1, $$2}'

stop-containers: ## Stop and remove running Docker containers
	@echo "Cleaning up existing containers..."
	docker-compose down 2>/dev/null || true

clear-nodemodules: ## Remove frontend node_modules and lock file
	@echo "Cleaning frontend dependencies..."
	rm -rf web-app/node_modules web-app/package-lock.json

dev-containers: stop-containers ## Build and start dev Docker containers
	@echo "Starting E-commerce App in Development Mode..."
	docker-compose -f docker-compose.yml up --build --force-recreate
	@echo "Application should be running at:"
	@echo "   Frontend: http://localhost:5173"
	@echo "   Backend:  http://localhost:3000"

prod-containers: stop-containers ## Build and start prod Docker containers
	@echo "Starting E-commerce App in Production Mode..."
	docker compose -f docker-compose.prod.yml up --build
	@echo "Application should be running at:"
	@echo "   Frontend / Nginx: http://localhost:80"

security-audit: ## Run static security analysis (Brakeman, RuboCop Security, JWT tests)
	@echo "==> Running Brakeman AST security scanner..."
	@if docker ps --format '{{.Names}}' | grep -q 'e-commerce-backend-1'; then \
		docker exec e-commerce-backend-1 bundle exec brakeman -q --ensure-ignore-notes; \
	else \
		cd backend-api && bundle exec brakeman -q --ensure-ignore-notes; \
	fi
	@echo "==> Running RuboCop Security cops..."
	@if docker ps --format '{{.Names}}' | grep -q 'e-commerce-backend-1'; then \
		docker exec e-commerce-backend-1 bundle exec rubocop --only Security; \
	else \
		cd backend-api && bundle exec rubocop --only Security; \
	fi
	@echo "==> Running JWT regression security suite..."
	@if docker ps --format '{{.Names}}' | grep -q 'e-commerce-backend-1'; then \
		docker exec e-commerce-backend-1 bin/rails test test/services/json_web_token_test.rb; \
	else \
		cd backend-api && bin/rails test test/services/json_web_token_test.rb; \
	fi
	@echo "✅ All automated security quality gates passed!"


