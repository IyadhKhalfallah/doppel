PREFIX ?= /usr/local
BINDIR := $(PREFIX)/bin

.PHONY: help install uninstall lint test check app

help:
	@echo "make install   install doppel to $(BINDIR) (override with PREFIX=...)"
	@echo "make uninstall remove it"
	@echo "make lint      run shellcheck"
	@echo "make test      run the integration tests (macOS)"
	@echo "make app       build Doppel.app into app/build/ (needs Xcode)"

install:
	install -d "$(BINDIR)"
	install -m 0755 doppel "$(BINDIR)/doppel"
	@echo "Installed $(BINDIR)/doppel"

uninstall:
	rm -f "$(BINDIR)/doppel"

lint:
	shellcheck -s bash doppel tests/run.sh install.sh

test:
	bash tests/run.sh

check: lint test

app:
	bash app/build.sh
