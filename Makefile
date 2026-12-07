# NeXTerm Mac tests. The guest build of the same sources: tools/guest-build.sh -vm VM core.
#
#   make test       themes-check, c89 pedantic build (-Werror), the runner, a libc symbol
#                   check against the guest's sys.nm, then an ASan+UBSan build and run
#   make themes-check   core/nttheme_tab.h must equal tools/gen-themes.py's output for themes/*.plist
#   make refcheck   every fixture's text rows against tmux (tools/refcheck.py)
#   make audit AUDIT_EXTRA=FILE [SYSNM=...]   the pre-publish audit of all history (tools/audit.py)
#   make clean

CC      = clang
# -Wno-deprecated-declarations: the macOS SDK marks sprintf deprecated, and the
# guest libc has no snprintf, so the runner keeps sprintf with bounded formats.
CFLAGS  = -std=c89 -pedantic -Wall -Wextra -Werror -Wno-deprecated-declarations -O1 -fno-stack-protector -Icore
SANFLAGS = -std=c89 -pedantic -Wall -Wextra -Werror -Wno-deprecated-declarations -O1 -g -Icore \
           -fsanitize=address,undefined -fno-sanitize-recover=all -fno-omit-frame-pointer
CORE    = core/ntutf8.c core/ntwidth.c core/ntenc.c core/ntparse.c core/ntscreen.c \
          core/ntscroll.c core/ntkeys.c core/ntreply.c core/ntdump.c core/ntselect.c \
          core/ntsearch.c core/ntmouse.c core/nttheme.c
HDRS    = core/nt.h core/ntint.h core/ntwidth_tab.h core/ntenc_tab.h core/ntcompose_tab.h \
          core/nttheme_tab.h
# The runner: run_tests.c and one unit file for each M2 core part.
TESTS   = test/run_tests.c test/t_hist.c test/t_select.c test/t_search.c test/t_mouse.c \
          test/t_theme.c
OBJDIR  = obj
# The sibling layout of openstep-dev: openstep-nexterm next to openstep-xtools.
SYSNM  ?= $(CURDIR)/../openstep-xtools/sysroot/sys.nm
# make audit AUDIT_EXTRA=FILE: FILE holds one regex per line (private names) and stays outside this repository.
AUDIT_EMAIL = $(shell git config user.email)

.PHONY: test refcheck clean symcheck themes-check audit

test: themes-check $(OBJDIR)/run_tests $(OBJDIR)/run_tests_san symcheck
	$(OBJDIR)/run_tests -f test/fixtures
	ASAN_OPTIONS=detect_leaks=0 UBSAN_OPTIONS=print_stacktrace=1 $(OBJDIR)/run_tests_san -f test/fixtures

$(OBJDIR)/run_tests: $(CORE) $(HDRS) $(TESTS) test/tests.h
	@mkdir -p $(OBJDIR)
	$(CC) $(CFLAGS) -Itest -o $@ $(CORE) $(TESTS)

$(OBJDIR)/run_tests_san: $(CORE) $(HDRS) $(TESTS) test/tests.h
	@mkdir -p $(OBJDIR)
	$(CC) $(SANFLAGS) -Itest -o $@ $(CORE) $(TESTS)

# Every libc symbol that the core needs must exist in the guest libc (sys.nm).
symcheck: $(CORE) $(HDRS)
	@mkdir -p $(OBJDIR)/sym
	@for f in $(CORE); do $(CC) $(CFLAGS) -c -o $(OBJDIR)/sym/$$(basename $$f .c).o $$f || exit 1; done
	@if [ ! -f "$(SYSNM)" ]; then echo "symcheck: SKIP (no $(SYSNM); set SYSNM)"; exit 0; fi; \
	 nm -u $(OBJDIR)/sym/*.o | grep '^_' | sort -u > $(OBJDIR)/sym/undef.txt; \
	 nm -g $(OBJDIR)/sym/*.o | awk '$$2 ~ /^[TDBSC]$$/ {print $$3}' | sort -u > $(OBJDIR)/sym/defined.txt; \
	 bad=0; for s in $$(cat $(OBJDIR)/sym/undef.txt); do \
	   grep -qx "$$s" $(OBJDIR)/sym/defined.txt && continue; \
	   grep -qw "$$s" "$(SYSNM)" || { echo "symcheck: $$s is not in the guest libc"; bad=1; }; \
	 done; \
	 [ $$bad = 0 ] && echo "symcheck: OK (every libc symbol of the core is in sys.nm)"; exit $$bad

# The committed header must match the theme files (a theme change needs tools/gen-themes.py).
themes-check:
	@mkdir -p $(OBJDIR)
	@python3 tools/gen-themes.py -o $(OBJDIR)/nttheme_tab.h.new
	@diff -u core/nttheme_tab.h $(OBJDIR)/nttheme_tab.h.new > /dev/null || \
	 { echo "themes-check: core/nttheme_tab.h is stale; run tools/gen-themes.py"; \
	   diff -u core/nttheme_tab.h $(OBJDIR)/nttheme_tab.h.new | head -20; exit 1; }
	@echo "themes-check: OK (core/nttheme_tab.h matches themes/*.plist)"

refcheck: $(OBJDIR)/run_tests
	python3 tools/refcheck.py

# Pre-publish audit: every object of every ref. It prints findings, never matched text.
# The NeXT header hash check needs the sysroot of openstep-xtools (the folder of SYSNM). In a
# worktree outside openstep-dev, pass SYSNM=.../sys.nm. AUDIT_NO_SYSROOT=1 skips the check.
SYSROOT ?= $(dir $(SYSNM))
ifeq ($(AUDIT_NO_SYSROOT),)
AUDIT_SYS = --sysroot "$(SYSROOT)"
else
AUDIT_SYS = --no-sysroot
endif
audit:
	@if [ -z "$(AUDIT_EXTRA)" ]; then echo "audit: set AUDIT_EXTRA=FILE (one regex per line, outside the repository)"; exit 2; fi
	@if [ -z "$(AUDIT_NO_SYSROOT)" ] && [ ! -d "$(SYSROOT)" ]; then echo "audit: no sysroot folder $(SYSROOT); set SYSNM=.../openstep-xtools/sysroot/sys.nm, or AUDIT_NO_SYSROOT=1 to skip the NeXT header hash check"; exit 2; fi
	@/usr/bin/python3 -I tools/audit.py --repo . --allow-email "$(AUDIT_EMAIL)" --extra "$(AUDIT_EXTRA)" \
	  --known tools/audit-known.txt $(AUDIT_SYS)

# For tools/fuzzref.py (ctypes).
$(OBJDIR)/libnt.dylib: $(CORE) $(HDRS)
	@mkdir -p $(OBJDIR)
	$(CC) $(CFLAGS) -shared -o $@ $(CORE)

clean:
	rm -f $(OBJDIR)/run_tests $(OBJDIR)/run_tests_san $(OBJDIR)/libnt.dylib $(OBJDIR)/sym/*.o $(OBJDIR)/sym/*.txt \
	      $(OBJDIR)/nttheme_tab.h.new
