PACKER ?= packer
VARS ?= $(wildcard *.pkrvars.hcl)
VAR_FILES := $(foreach f,$(VARS),-var-file=$(f))

.PHONY: help keys init fmt validate build lint

help:
	@echo "make keys      create your signing keys (private keys stay in ~/.shirudo-operator)"
	@echo "make init      install the Packer hcloud plugin"
	@echo "make validate  check the template"
	@echo "make build     build the snapshot (needs HCLOUD_TOKEN)"

keys:
	scripts/operator.sh init-keys

init:
	$(PACKER) init .

fmt:
	$(PACKER) fmt .

validate: init
	$(PACKER) validate $(VAR_FILES) .

build: init
	@test -n "$$HCLOUD_TOKEN" || { echo "HCLOUD_TOKEN is not set" >&2; exit 1; }
	$(PACKER) build $(VAR_FILES) .

lint:
	shellcheck scripts/*.sh image/systemd/*.sh image/dracut/*/*.sh
	$(PACKER) fmt -check .
