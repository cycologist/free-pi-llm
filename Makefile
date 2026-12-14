.PHONY: check scrape render dry-run install verify clean

PYTHON ?= python3

check:
	$(PYTHON) -m json.tool data/agents.json >/dev/null
	$(PYTHON) -m json.tool data/models.json >/dev/null
	$(PYTHON) -m json.tool config/targets.json >/dev/null
	$(PYTHON) -m py_compile scripts/scrape.py scripts/render.py
	$(PYTHON) -m unittest discover -s tests -v
	bash -n scripts/install.sh
	bash -n scripts/verify.sh
	bash -n scripts/amd-uma.sh
	bash -n scripts/install-shifter.sh
	bash -n scripts/runtime.sh
	bash -n scripts/models.sh
	bash -n scripts/mypi.sh
	bash -n scripts/pi-rust-agent.sh
	bash -n scripts/egpu-deferred.sh

scrape:
	$(PYTHON) scripts/scrape.py

render:
	$(PYTHON) scripts/render.py

dry-run:
	./scripts/install.sh --dry-run --profile auto

install:
	./scripts/install.sh --agent pi_rust --profile auto

verify:
	./scripts/verify.sh --start

clean:
	rm -rf __pycache__ scripts/__pycache__ tests/__pycache__
