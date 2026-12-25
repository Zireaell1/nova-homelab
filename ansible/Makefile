# --- TAGS (e.g., t=caddy) ---
ifdef t
  TAG_FLAG := --tags "$(t)"
endif

# --- SKIP TAGS (e.g., s=frigate,immich) ---
ifdef s
  SKIP_FLAG := --skip-tags "$(s)"
endif

# --- LIMIT TO HOSTS (e.g., l=dev-vm) ---
ifdef l
  LIMIT_FLAG := --limit "$(l)"
endif

# --- DRY-RUN (e.g., c=1) ---
ifdef c
  CHECK_FLAG := --check
endif

# --- MANUAL BECOME (-K) (e.g., k=1) ---
ifdef k
  BECOME_FLAG := -K
endif

# --- EXTRA VARS (e.g., e=podman_service_changed_extra=true) ---
ifdef e
  EXTRA_FLAG := -e "$(e)"
endif

# --- RESTORE (targets=a,b snapshot=<id> repo=local|b2 list=1 wait=1) ---
RESTORE_VARS := $(if $(targets),-e restore_targets=$(targets)) $(if $(snapshot),-e restore_snapshot=$(snapshot)) \
	$(if $(repo),-e restore_repo=$(repo)) $(if $(list),-e restore_list=true) $(if $(wait),-e restore_wait=true)

# --- BASE COMMAND ---
CMD = uv run ansible-playbook $(TAG_FLAG) $(SKIP_FLAG) $(LIMIT_FLAG) $(CHECK_FLAG) $(BECOME_FLAG) $(EXTRA_FLAG)

# --- PLAYBOOK LISTS ---
ROOT_PLAYBOOKS := site
DIR_PLAYBOOKS := nova_system nova_services orion_system orion_services nova_update nova_update_check orion_update versions nova_backup dev_vms

.PHONY: help deps lint fmt check preview docs_build docs_serve nova_restore $(ROOT_PLAYBOOKS) $(DIR_PLAYBOOKS)

help:
	@echo "Usage:"
	@echo "  make <playbook> [t=tags] [s=tags] [l=hosts] [c=1] [k=1] [e=var=value]"
	@echo ""
	@echo "Options:"
	@echo "  t=a,b      only these tags (role names)"
	@echo "  s=a,b      skip these tags"
	@echo "  l=a,b      only these hosts (dev_vms: dev-vm, console-vm)"
	@echo "  c=1        check mode (dry run, with diff)"
	@echo "  k=1        ask for the become password (-K) on playbooks that don't already"
	@echo "  e=k=v      extra variable"
	@echo ""
	@echo "Setup and checks:"
	@echo "  make deps                (sync .venv from uv.lock, install collections into .collections)"
	@echo "  make lint                (ansible-lint + yamllint + ruff; shellcheck runs in CI only)"
	@echo "  make fmt                 (ruff: fix what it can, then format the Python scripts)"
	@echo "  make check               (structural checks from scripts/ci, same as CI)"
	@echo "  make versions            (read-only; watched package versions on both hosts, diff vs the last run)"
	@echo "  make preview             (themed files rendered from theme.yml into .cache/preview, open index.html)"
	@echo "  make docs_serve          (the docs website locally, http://localhost:8000)"
	@echo "  make docs_build          (the docs website into build/site, like CI)"
	@echo ""
	@echo "Playbooks (root directory):"
	@echo "  make site                (Auto -K; all four plays, for a rebuild or a full idempotency check)"
	@echo ""
	@echo "Playbooks (playbooks/ directory):"
	@echo "  make nova_system         (Auto -K)"
	@echo "  make orion_system        (Auto -K)"
	@echo "  make nova_update         (Auto -K)"
	@echo "  make nova_update_check   (Auto -K)"
	@echo "  make orion_update        (Auto -K)"
	@echo "  make nova_services"
	@echo "  make orion_services"
	@echo "  make dev_vms             (tools on the VMs; start them first: vm start dev)"
	@echo ""
	@echo "Examples:"
	@echo "  make nova_services c=1                                             (dry-run all tasks)"
	@echo "  make nova_system t=shell c=1                                       (dry-run only 'shell' tag)"
	@echo "  make nova_services s=frigate,immich                                (everything except these roles)"
	@echo "  make nova_services k=1                                             (force -K on services)"
	@echo "  make lint check                                                    (the linters and checks from CI)"
	@echo "  make nova_services t=grafana e=podman_service_changed_extra=true   (force a restart)"
	@echo ""
	@echo "Backup and restore:"
	@echo "  make nova_backup         (the nightly backup now)"
	@echo "  make nova_restore [targets=..] [snapshot=<id>] [repo=b2] [list=1] [wait=1]  (runs homelab-restore on Nova -> /mnt/backup/restore/<time>)"

# --- SETUP ---
deps:
	uv sync --locked
	uv run ansible-galaxy collection install -r requirements.yml

# --- CHECKS ---
lint:
	uv run ansible-lint
	uv run ansible-lint ../scripts/*/*.yml ../scripts/test/backup/render.yml
	uv run yamllint -c .yamllint -s . ../.github/ ../scripts/
	cd .. && uv run ruff check . && uv run ruff format --check .

fmt:
	cd .. && uv run ruff check --fix . && uv run ruff format .

check:
	uv run python ../scripts/ci/run.py

preview:
	uv run ansible-playbook ../scripts/dev/preview_theme.yml

# --- DOCS WEBSITE (zensical.toml; README + docs/ -> build/docs -> build/site) ---
docs_build:
	cd .. && uv run --locked --isolated --only-group docs python scripts/docs/prepare_site.py && uv run --locked --isolated --only-group docs zensical build --clean

docs_serve:
	cd .. && uv run --locked --isolated --only-group docs python scripts/docs/prepare_site.py && uv run --locked --isolated --only-group docs zensical serve

# --- TARGET-SPECIFIC VARIABLES ---
site nova_system orion_system nova_update nova_update_check orion_update: BECOME_FLAG = -K

# --- RUN RULES ---
$(ROOT_PLAYBOOKS):
	$(CMD) $@.yml

$(DIR_PLAYBOOKS):
	$(CMD) playbooks/$@.yml

nova_restore:
	$(CMD) playbooks/$@.yml $(RESTORE_VARS)
