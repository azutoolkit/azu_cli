PREFIX=/usr/local
INSTALL_DIR=$(PREFIX)/bin
AZU_SYSTEM=$(INSTALL_DIR)/azu

# Manpage installation directories
MANPREFIX=$(PREFIX)/share/man
MANDIR=$(MANPREFIX)/man1

OUT_DIR=$(CURDIR)/bin
AZU=$(OUT_DIR)/azu
SOURCE_FILE=src/azu_cli.cr

all: build | link

# bin/azu is rebuilt when a source or a template changes (the templates are compiled into the binary).
AZU_SOURCES=$(shell find src -type f) shard.yml shard.lock

.PHONY: build
build: $(AZU)

$(AZU): $(AZU_SOURCES) | $(OUT_DIR)
	shards build --production

# The checks CI runs, in the order it runs them.
.PHONY: format
format:
	crystal tool format src spec

.PHONY: lint
lint:
	crystal tool format --check src spec
	crystal run lib/ameba/bin/ameba.cr -- ./src
	python3 scripts/check_docs.py

# The integration specs run bin/azu, so it is built first.
.PHONY: spec
spec: build
	crystal spec

# Generate a project with bin/azu, compile it, boot it and drive it (web, then api), then every generator, then
# check that the generator pages show what the generators write.
.PHONY: e2e
e2e: build
	scripts/e2e_generated_app.sh web
	scripts/e2e_generated_app.sh api
	scripts/check_generators.sh web
	scripts/check_generators.sh api
	python3 scripts/check_generator_docs.py

.PHONY: check
check: lint spec e2e

$(OUT_DIR) $(INSTALL_DIR):
	 @mkdir -p $@

$(MANDIR):
	@mkdir -p $(MANDIR)

.PHONY: run
run:
	$(AZU)

.PHONY: install
install: build install-man | $(INSTALL_DIR)
	rm -f $(AZU_SYSTEM)
	cp $(AZU) $(AZU_SYSTEM)

.PHONY: install-man
install-man: man | $(MANDIR)
	@echo "Installing man page to $(MANDIR)"
	cp docs/man/azu.1 $(MANDIR)/azu.1
	gzip -f $(MANDIR)/azu.1

.PHONY: uninstall-man
uninstall-man:
	@echo "Removing man page from $(MANDIR)"
	rm -f $(MANDIR)/azu.1.gz $(MANDIR)/azu.1

.PHONY: link
link: build | $(INSTALL_DIR)
	@echo "Symlinking $(AZU) to $(AZU_SYSTEM)"
	ln -s $(AZU) $(AZU_SYSTEM)

.PHONY: force_link
force_link: build | $(INSTALL_DIR)
	@echo "Symlinking $(AZU) to $(AZU_SYSTEM)"
	ln -sf $(AZU) $(AZU_SYSTEM)

.PHONY: uninstall
uninstall: uninstall-man
	rm -f $(AZU_SYSTEM)

.PHONY: clean
clean:
	rm -rf $(AZU)

.PHONY: distclean
distclean:
	rm -rf $(AZU) .crystal .shards libs lib

# CLI_REFERENCE.md (the block between its markers) and the man page are written from the commands themselves;
# spec/azu_cli/commands/reference_spec.cr fails when the committed files differ.
.PHONY: reference
reference: build
	python3 scripts/write_reference.py

.PHONY: man
man: reference
