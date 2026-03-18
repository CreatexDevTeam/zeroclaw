.PHONY: build up down restart logs web

build:
	docker compose build

up:
	docker compose up -d

down:
	docker compose down

restart: down up

logs:
	docker compose logs -f

web:
	cd web && npm run build
