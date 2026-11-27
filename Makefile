NVIM ?= nvim
PLENARY_PATH ?= $(HOME)/.local/share/nvim/lazy/plenary.nvim

.PHONY: test

test:
	PLENARY_PATH="$(PLENARY_PATH)" $(NVIM) --headless --noplugin \
		-u tests/minimal_init.lua \
		-c "PlenaryBustedDirectory tests { minimal_init = 'tests/minimal_init.lua' }"
