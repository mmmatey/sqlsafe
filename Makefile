SHELL := /bin/bash
PREFIX ?= /opt/sqlsafe
COMPOSE := docker compose -f tests/docker-compose.yml -p sqlsafe-tests

SH_FILES := bin/sqlsafe install.sh $(shell find lib tests examples -name '*.sh')

.PHONY: help lint test test-unit test-integration test-docker clean-docker install uninstall

help:
	@echo "make lint              shellcheck all scripts"
	@echo "make test-unit         unit tests (Linux, bash >= 4)"
	@echo "make test-integration  integration tests (needs MariaDB/PostgreSQL, see tests/docker-compose.yml)"
	@echo "make test-docker       lint + unit + integration in Docker (works on macOS too)"
	@echo "make install           install to $(PREFIX) (run as root)"

lint:
	shellcheck -x $(SH_FILES)

test-unit:
	bash tests/unit.sh

test-integration:
	bash tests/integration/run.sh

test: lint test-unit

test-docker:
	$(COMPOSE) build runner
	$(COMPOSE) run --rm runner bash tests/ci.sh; rc=$$?; $(COMPOSE) down -v >/dev/null 2>&1; exit $$rc

clean-docker:
	$(COMPOSE) down -v --rmi local

install:
	./install.sh --prefix $(PREFIX)

uninstall:
	./install.sh --prefix $(PREFIX) --uninstall
