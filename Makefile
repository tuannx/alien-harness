# Alien Repository Template Makefile
# Pin your upstream Alien checkout via ALIEN_DIR (matching ALIEN_REV).

ALIEN_DIR ?= ../alien
ALIEN_BIN_DIR := $(ALIEN_DIR)/build
ALIEN_LIB_DIR := $(ALIEN_DIR)/lib
ALIEN := $(ALIEN_BIN_DIR)/alien
ALIEN_RUN := $(ALIEN_BIN_DIR)/alien-run
ALIEN_FMT := $(ALIEN_BIN_DIR)/alien-fmt
ALIEN_PIT ?= $(shell command -v alien-pit 2>/dev/null || echo $(HOME)/.local/bin/alien-pit)
CHECK_HEAD ?= HEAD

.PHONY: install-hooks check build build-binaries build-sandbox build-win64 test bench bench-cache pit clean

# Atomically install immutable trusted hooks, all 5 Alien toolchain binaries, Alien lib/,
# and tools/scripts/ into <git-common-dir>/alien-trusted-hooks.d/v-<sha256-16>, verify
# check_pre_push.aln --self-test from the snapshot, and point core.hooksPath at it.
install-hooks:
	@set -eu; \
	if command -v sha256sum >/dev/null 2>&1; then \
	  SHA_CMD="sha256sum"; \
	  SHA_CHK="sha256sum -c --status"; \
	elif command -v shasum >/dev/null 2>&1; then \
	  SHA_CMD="shasum -a 256"; \
	  SHA_CHK="shasum -a 256 -c -s"; \
	else \
	  echo "install-hooks: neither sha256sum nor shasum found (fail-closed)" >&2; \
	  exit 1; \
	fi; \
	for bin in alien alien-compiler alien-fmt alien-run alien-test; do \
	  if [ ! -x "$(ALIEN_BIN_DIR)/$$bin" ]; then \
	    echo "install-hooks: missing $(ALIEN_BIN_DIR)/$$bin (set ALIEN_DIR or build Alien toolchain)" >&2; \
	    exit 1; \
	  fi; \
	done; \
	if [ ! -d "$(ALIEN_LIB_DIR)" ]; then \
	  echo "install-hooks: missing $(ALIEN_LIB_DIR) (set ALIEN_DIR to your alien checkout)" >&2; \
	  exit 1; \
	fi; \
	CDIR=$$(cd "$$(git -c core.hooksPath=/dev/null rev-parse --git-common-dir)" && pwd -P); \
	VROOT="$$CDIR/alien-trusted-hooks.d"; \
	mkdir -p "$$VROOT"; \
	STAGE=$$(mktemp -d "$$VROOT/stage-XXXXXXXX"); \
	INV_TMP=$$(mktemp -d "$${TMPDIR:-/tmp}/install-hooks-inv-XXXXXX"); \
	cleanup() { \
	  if [ -n "$$STAGE" ] && [ -d "$$STAGE" ]; then \
	    chmod -R u+w "$$STAGE" 2>/dev/null || true; \
	    rm -rf "$$STAGE"; \
	    STAGE=""; \
	  fi; \
	  if [ -n "$$INV_TMP" ] && [ -d "$$INV_TMP" ]; then rm -rf "$$INV_TMP"; INV_TMP=""; fi; \
	}; \
	on_sig() { cleanup; exit 130; }; \
	trap 'cleanup' EXIT; \
	trap 'on_sig' HUP INT TERM; \
	mkdir -p "$$STAGE/tools"; \
	cp -f .githooks/pre-commit "$$STAGE/pre-commit"; \
	cp -f .githooks/pre-push "$$STAGE/pre-push"; \
	for bin in alien alien-compiler alien-fmt alien-run alien-test; do \
	  cp -f "$(ALIEN_BIN_DIR)/$$bin" "$$STAGE/$$bin"; \
	done; \
	cp -R "$(ALIEN_LIB_DIR)" "$$STAGE/lib"; \
	cp -R tools/scripts "$$STAGE/tools/scripts"; \
	find "$$STAGE" ! -type f ! -type d > "$$INV_TMP/stage.bad"; \
	if [ -s "$$INV_TMP/stage.bad" ]; then \
	  echo "install-hooks: symlinks or special files forbidden inside snapshot (fail-closed)" >&2; \
	  exit 1; \
	fi; \
	chmod 0755 "$$STAGE/pre-commit" "$$STAGE/pre-push" "$$STAGE/alien" "$$STAGE/alien-compiler" \
	  "$$STAGE/alien-fmt" "$$STAGE/alien-run" "$$STAGE/alien-test" "$$STAGE/tools/scripts/check_pre_push.aln"; \
	PATH="/usr/bin:/bin" "$$STAGE/alien-run" --lib-dir "$$STAGE/lib" \
	  "$$STAGE/tools/scripts/check_pre_push.aln" --self-test >/dev/null; \
	(cd "$$STAGE" && LC_ALL=C find . ! -name . -print0 > "$$INV_TMP/stage.all.nul"); \
	tr '\n' '\001' < "$$INV_TMP/stage.all.nul" | tr '\0' '\n' > "$$INV_TMP/stage.all.raw"; \
	if grep -q "$$(printf '\001')" "$$INV_TMP/stage.all.raw" 2>/dev/null; then \
	  echo "install-hooks: newline forbidden in snapshot path (fail-closed)" >&2; \
	  exit 1; \
	fi; \
	(cd "$$STAGE" && LC_ALL=C find lib tools/scripts -type f -print0 > "$$INV_TMP/sub.nul"); \
	{ printf '%s\n' pre-commit pre-push alien alien-compiler alien-fmt alien-run alien-test; \
	  tr '\0' '\n' < "$$INV_TMP/sub.nul"; } | LC_ALL=C sort > "$$INV_TMP/all.sorted"; \
	(cd "$$STAGE" && tr '\n' '\0' < "$$INV_TMP/all.sorted" | xargs -0 $$SHA_CMD > .hook-manifest.sha256); \
	HASH16=$$($$SHA_CMD "$$STAGE/.hook-manifest.sha256" | awk '{print substr($$1, 1, 16)}'); \
	find "$$STAGE/lib" "$$STAGE/tools/scripts" -type f -exec chmod 0444 {} +; \
	chmod 0555 "$$STAGE/pre-commit" "$$STAGE/pre-push" "$$STAGE/alien" "$$STAGE/alien-compiler" \
	  "$$STAGE/alien-fmt" "$$STAGE/alien-run" "$$STAGE/alien-test" "$$STAGE/tools/scripts/check_pre_push.aln"; \
	chmod 0444 "$$STAGE/.hook-manifest.sha256"; \
	chmod -R a-w "$$STAGE"; \
	VDIR="$$VROOT/v-$$HASH16"; \
	SBASE=$$(basename "$$STAGE"); \
	verify_vdir() { \
	  d="$$1"; \
	  [ -s "$$d/.hook-manifest.sha256" ] || return 1; \
	  find "$$d" ! -type f ! -type d > "$$INV_TMP/chk.bad" || return 1; \
	  [ ! -s "$$INV_TMP/chk.bad" ] || return 1; \
	  cmp -s "$$STAGE/.hook-manifest.sha256" "$$d/.hook-manifest.sha256" || return 1; \
	  (cd "$$d" && LC_ALL=C find . ! -name . -print0 > "$$INV_TMP/chk.all.nul") || return 1; \
	  tr '\n' '\001' < "$$INV_TMP/chk.all.nul" | tr '\0' '\n' > "$$INV_TMP/chk.all.raw"; \
	  if grep -q "$$(printf '\001')" "$$INV_TMP/chk.all.raw" 2>/dev/null; then return 1; fi; \
	  (cd "$$d" && LC_ALL=C find . -type f ! -path './.hook-manifest.sha256' -print0 > "$$INV_TMP/chk.nul") || return 1; \
	  tr '\0' '\n' < "$$INV_TMP/chk.nul" | sed 's|^\./||' | LC_ALL=C sort > "$$INV_TMP/chk.actual"; \
	  awk '{sub(/^[^[:space:]]+[[:space:]]+\*?/, ""); print}' "$$d/.hook-manifest.sha256" | LC_ALL=C sort > "$$INV_TMP/chk.expect"; \
	  cmp -s "$$INV_TMP/chk.actual" "$$INV_TMP/chk.expect" || return 1; \
	  (cd "$$d" && $$SHA_CHK .hook-manifest.sha256); \
	}; \
	if ! verify_vdir "$$STAGE"; then \
	  echo "install-hooks: freshly staged snapshot failed pre-publish inventory/manifest check (fail-closed)" >&2; \
	  exit 1; \
	fi; \
	if [ -d "$$VDIR" ]; then \
	  if verify_vdir "$$VDIR"; then \
	    cleanup; \
	  else \
	    echo "install-hooks: existing snapshot $$VDIR failed integrity check (fail-closed); recover with: chmod -R u+w '$$VDIR' && rm -rf '$$VDIR' && make ALIEN_DIR=<path-to-alien> install-hooks" >&2; \
	    exit 1; \
	  fi; \
	else \
	  if mv -T "$$STAGE" "$$VDIR" 2>/dev/null; then \
	    STAGE=""; \
	  elif [ ! -d "$$VDIR" ] && mv "$$STAGE" "$$VDIR" 2>/dev/null && [ ! -e "$$VDIR/$$SBASE" ]; then \
	    STAGE=""; \
	  elif [ -d "$$VDIR" ] && verify_vdir "$$VDIR"; then \
	    cleanup; \
	  else \
	    echo "install-hooks: failed to atomically publish snapshot $$VDIR" >&2; \
	    exit 1; \
	  fi; \
	fi; \
	set_cfg() { \
	  scope="$$1"; \
	  n=0; \
	  until git config "$$scope" core.hooksPath "$$VDIR" 2>/dev/null; do \
	    n=$$((n + 1)); \
	    if [ "$$n" -ge 40 ]; then git config "$$scope" core.hooksPath "$$VDIR"; fi; \
	    sleep 0.05; \
	  done; \
	}; \
	set_cfg --local; \
	SCOPE=""; \
	if [ "$$(git config --bool --get extensions.worktreeConfig 2>/dev/null || echo false)" = "true" ]; then \
	  set_cfg --worktree; \
	  SCOPE=" (worktree + local config)"; \
	fi; \
	EFF=$$(git config --includes --get core.hooksPath 2>/dev/null || true); \
	if [ "$$EFF" != "$$VDIR" ]; then \
	  echo "install-hooks: effective core.hooksPath ('$$EFF') != '$$VDIR'; inspect 'git config --show-origin --includes --get-all core.hooksPath'" >&2; \
	  exit 1; \
	fi; \
	echo "[OK] Installed and verified trusted hooks + 5-binary toolchain in $$VDIR$$SCOPE"

# Run the Pure-Alien gate self-test, staged/HEAD gate check, and alien-fmt --check on tracked .aln/.als files.
check:
	@set -eu; \
	if [ ! -x "$(ALIEN_RUN)" ] || [ ! -x "$(ALIEN_FMT)" ]; then \
	  echo "check: missing $(ALIEN_RUN) or $(ALIEN_FMT) (set ALIEN_DIR to your alien checkout)" >&2; \
	  exit 1; \
	fi; \
	ALIEN_TRUSTED_FMT="$(ALIEN_FMT)" "$(ALIEN_RUN)" --lib-dir "$(ALIEN_LIB_DIR)" tools/scripts/check_pre_push.aln --self-test; \
	TREF=$$(git -c core.hooksPath=/dev/null show-ref --verify --hash refs/remotes/origin/main 2>/dev/null || true); \
	if [ -n "$$TREF" ]; then \
	  ALIEN_TRUSTED_FMT="$(ALIEN_FMT)" "$(ALIEN_RUN)" --lib-dir "$(ALIEN_LIB_DIR)" tools/scripts/check_pre_push.aln --staged --trusted-ref "$$TREF"; \
	  HEAD_SHA=$$(git -c core.hooksPath=/dev/null rev-parse --verify --end-of-options "$(CHECK_HEAD)^{commit}") || { \
	    echo "check: cannot resolve CHECK_HEAD='$(CHECK_HEAD)' to a commit (fail-closed)" >&2; \
	    exit 1; \
	  }; \
	  if [ "$$HEAD_SHA" != "$$TREF" ]; then \
	    ALIEN_TRUSTED_FMT="$(ALIEN_FMT)" "$(ALIEN_RUN)" --lib-dir "$(ALIEN_LIB_DIR)" tools/scripts/check_pre_push.aln \
	      --base "$$TREF" --head "$$HEAD_SHA" --trusted-ref "$$TREF" --skip-review-trailer; \
	  fi; \
	elif git -c core.hooksPath=/dev/null rev-parse --verify HEAD >/dev/null 2>&1 || \
	     [ -n "$$(git -c core.hooksPath=/dev/null ls-files --cached | head -n 1)" ]; then \
	  ALIEN_TRUSTED_FMT="$(ALIEN_FMT)" "$(ALIEN_RUN)" --lib-dir "$(ALIEN_LIB_DIR)" tools/scripts/check_pre_push.aln --staged --bootstrap; \
	fi; \
	git -c core.hooksPath=/dev/null ls-files -z ':(icase)*.aln' ':(icase)*.als' | \
	  xargs -0 sh -c 'fmt="$$1"; shift; if [ "$$#" -gt 0 ]; then "$$fmt" --check -- "$$@"; fi' _ "$(ALIEN_FMT)"

# Compile pure-Alien native binaries (strict-types + ACR actor runtime at -O2).
# Set ALIEN_TARGET (e.g. aarch64-apple-darwin) to target a specific platform; Darwin uses --link-exe.
# Reusable shell recipe to build and atomically publish alien-sandbox into $$SBX_DEST_DIR (no recursive Make).
SBX_OUT_DIR ?= build
ALIEN_TARGET ?=
define BUILD_SANDBOX_SH
set -eu; \
umask 022; \
if [ "$$(uname -s)" = "Linux" ] && ! printf '%s' "$(ALIEN_TARGET)" | grep -q "darwin"; then \
  SBX_TGT="x86-64-linux"; SBX_SRC="src/sandbox_helper/linux_sandbox_x64.als"; \
  if [ "$$(uname -m)" = "aarch64" ] || printf '%s' "$(ALIEN_TARGET)" | grep -q "aarch64"; then \
    SBX_TGT="aarch64-linux"; SBX_SRC="src/sandbox_helper/linux_sandbox_a64.als"; \
  fi; \
  if [ -L "$$SBX_DEST_DIR" ]; then echo "error: $$SBX_DEST_DIR must not be a symlink" >&2; exit 1; fi; \
  mkdir -p "$$SBX_DEST_DIR"; \
  chmod 0755 "$$SBX_DEST_DIR"; \
  if [ -L "$$SBX_DEST_DIR" ] || [ ! -d "$$SBX_DEST_DIR" ] || [ "$$(stat -c '%u' "$$SBX_DEST_DIR")" != "$$(id -u)" ] || [ "$$(( 0$$(stat -c '%a' "$$SBX_DEST_DIR") & 022 ))" -ne 0 ]; then \
    echo "error: $$SBX_DEST_DIR directory must be owner-owned and not group/world-writable" >&2; exit 1; \
  fi; \
  SBX_TMP=$$(umask 077 && mktemp -d "$$SBX_DEST_DIR/.sbx-stage-XXXXXX"); \
  trap 'rm -rf "$$SBX_TMP"' EXIT; \
  if [ "$$(stat -c '%d' "$$SBX_DEST_DIR")" != "$$(stat -c '%d' "$$SBX_TMP")" ]; then \
    echo "error: staging directory must reside on destination filesystem" >&2; exit 1; \
  fi; \
  "$(ALIEN)" --alien-s --allow-syscall --target "$$SBX_TGT" --file "$$SBX_SRC" --out-obj "$$SBX_TMP/alien-sandbox.o" || exit 1; \
  ld -nostdlib -static -e sbx_entry -o "$$SBX_TMP/alien-sandbox" "$$SBX_TMP/alien-sandbox.o" || exit 1; \
  chmod 0755 "$$SBX_TMP/alien-sandbox" || exit 1; \
  mv -f -T "$$SBX_TMP/alien-sandbox" "$$SBX_DEST_DIR/alien-sandbox" || exit 1; \
  rm -rf "$$SBX_TMP"; \
  trap - EXIT; \
fi
endef

build-sandbox:
	@SBX_DEST_DIR="$(SBX_OUT_DIR)"; $(BUILD_SANDBOX_SH)

build-binaries:
	@set -eu; \
	umask 022; \
	if [ -L build ]; then echo "error: build must not be a symlink" >&2; exit 1; fi; \
	mkdir -p build; \
	chmod 0755 build; \
	TARGET_ARGS=""; \
	OUT_FLAG="--out-elf"; \
	if [ -n "$(ALIEN_TARGET)" ]; then TARGET_ARGS="--target $(ALIEN_TARGET)"; fi; \
	if [ "$$(uname -s)" = "Darwin" ] || printf '%s' "$(ALIEN_TARGET)" | grep -q "darwin"; then \
	  OUT_FLAG="--link-exe"; \
	fi; \
	"$(ALIEN)" --check-only --strict-types --caps none --lib-dir src --lib-dir "$(ALIEN_LIB_DIR)" --file src/alien_harness/schema.aln; \
	"$(ALIEN)" --check-only --strict-types --caps none --lib-dir src --lib-dir "$(ALIEN_LIB_DIR)" --file src/alien_harness/rpc_wire.aln; \
	"$(ALIEN)" --check-only --strict-types --caps none --lib-dir src --lib-dir "$(ALIEN_LIB_DIR)" --file src/alien_harness/memory_ext.aln; \
	"$(ALIEN)" --check-only --strict-types --caps none --lib-dir src --lib-dir "$(ALIEN_LIB_DIR)" --file src/alien_harness/llm_cost.aln; \
	"$(ALIEN)" --check-only --strict-types --caps none --lib-dir src --lib-dir "$(ALIEN_LIB_DIR)" --file src/alien_harness/principles.aln; \
	"$(ALIEN)" --check-only --strict-types --caps none --lib-dir src --lib-dir "$(ALIEN_LIB_DIR)" --file src/alien_harness/policy_engine.aln; \
	"$(ALIEN)" --check-only --strict-types --caps none --lib-dir src --lib-dir "$(ALIEN_LIB_DIR)" --file src/alien_harness/repo_map.aln; \
	"$(ALIEN)" --check-only --strict-types --caps none --lib-dir src --lib-dir "$(ALIEN_LIB_DIR)" --file src/alien_harness/patch_engine.aln; \
	"$(ALIEN)" --check-only --strict-types --caps none --lib-dir src --lib-dir "$(ALIEN_LIB_DIR)" --file src/alien_harness/loop_guard.aln; \
	"$(ALIEN)" --check-only --strict-types --caps none --lib-dir src --lib-dir "$(ALIEN_LIB_DIR)" --file src/alien_harness/workflow_ext.aln; \
	"$(ALIEN)" --check-only --strict-types --caps none --lib-dir src --lib-dir "$(ALIEN_LIB_DIR)" --file src/alien_harness/diag_engine.aln; \
	"$(ALIEN)" --check-only --strict-types --caps none --lib-dir src --lib-dir "$(ALIEN_LIB_DIR)" --file src/alien_harness/evidence_gate.aln; \
	"$(ALIEN)" --check-only --strict-types --caps none --lib-dir src --lib-dir "$(ALIEN_LIB_DIR)" --file src/alien_harness/codegraph.aln; \
	"$(ALIEN)" --acr $$TARGET_ARGS --strict-types -O2 --lib-dir src/platform/posix --lib-dir src --lib-dir "$(ALIEN_LIB_DIR)" --file src/main.aln $$OUT_FLAG build/alien-harness; \
	"$(ALIEN)" --acr $$TARGET_ARGS --strict-types -O2 --lib-dir src/platform/posix --lib-dir src --lib-dir "$(ALIEN_LIB_DIR)" --file tests/rpc_e2e_test.aln $$OUT_FLAG build/rpc-e2e-test; \
	"$(ALIEN)" --acr $$TARGET_ARGS --strict-types -O2 --lib-dir src/platform/posix --lib-dir src --lib-dir "$(ALIEN_LIB_DIR)" --file tests/redteam_cache_test.aln $$OUT_FLAG build/redteam-cache-test; \
	"$(ALIEN)" $$TARGET_ARGS --strict-types -O2 --lib-dir src/platform/posix --lib-dir src --lib-dir "$(ALIEN_LIB_DIR)" --file tests/pit_unit_test.aln $$OUT_FLAG build/pit-unit-test; \
	"$(ALIEN)" $$TARGET_ARGS --strict-types -O2 --lib-dir src/platform/posix --lib-dir src --lib-dir "$(ALIEN_LIB_DIR)" --file tests/pit_gov_test.aln $$OUT_FLAG build/pit-gov-test; \
	"$(ALIEN)" $$TARGET_ARGS --strict-types -O2 --lib-dir src/platform/posix --lib-dir src --lib-dir "$(ALIEN_LIB_DIR)" --file tests/pit_intel_test.aln $$OUT_FLAG build/pit-intel-test; \
	"$(ALIEN)" $$TARGET_ARGS --strict-types -O2 --lib-dir src/platform/posix --lib-dir src --lib-dir "$(ALIEN_LIB_DIR)" --file tests/pit_flow_test.aln $$OUT_FLAG build/pit-flow-test; \
	"$(ALIEN)" $$TARGET_ARGS --strict-types -O2 --lib-dir src/platform/posix --lib-dir src --lib-dir "$(ALIEN_LIB_DIR)" --file tests/pit_diag_test.aln $$OUT_FLAG build/pit-diag-test; \
	"$(ALIEN)" $$TARGET_ARGS --strict-types -O2 --lib-dir src/platform/posix --lib-dir src --lib-dir "$(ALIEN_LIB_DIR)" --file tests/pit_evidence_test.aln $$OUT_FLAG build/pit-evidence-test; \
	"$(ALIEN)" $$TARGET_ARGS --strict-types -O2 --lib-dir src/platform/posix --lib-dir src --lib-dir "$(ALIEN_LIB_DIR)" --file tests/pit_codegraph_test.aln $$OUT_FLAG build/pit-codegraph-test; \
	"$(ALIEN)" --acr $$TARGET_ARGS --strict-types -O2 --lib-dir src/platform/posix --lib-dir src --lib-dir "$(ALIEN_LIB_DIR)" --file tests/redteam_intensive_test.aln $$OUT_FLAG build/redteam-intensive-test

build: build-binaries build-sandbox

# Cross-compile native Windows x86-64 ACR COFF object (link on Windows with lld-link/link.exe).
build-win64:
	@set -eu; \
	mkdir -p build; \
	"$(ALIEN)" --target win64 --acr --strict-types -O2 --lib-dir src/platform/win --lib-dir src --lib-dir "$(ALIEN_LIB_DIR)" --file src/main.aln --out-obj build/alien-harness-win64.obj

# Full test suite: template gate + strict pure checks + 30-suite self-test + GC 64 KiB stress + live RPC E2E.
test: check build
	@set -eu; \
	if [ "$$(uname -s)" = "Linux" ]; then \
	  SBX_REG=$$(umask 077 && mktemp -d); \
	  trap 'rm -rf "$$SBX_REG"' EXIT; \
	  mkdir -p "$$SBX_REG/alien-sandbox"; \
	  set +e; (SBX_DEST_DIR="$$SBX_REG"; $(BUILD_SANDBOX_SH)) >/dev/null 2>&1; SBX_RC=$$?; set -e; \
	  if [ "$$SBX_RC" -eq 0 ]; then \
	    echo "FAIL: build-sandbox must fail when destination is a directory" >&2; exit 1; \
	  fi; \
	  if [ -e "$$SBX_REG/alien-sandbox/alien-sandbox" ]; then \
	    echo "FAIL: build-sandbox moved helper inside existing destination directory" >&2; exit 1; \
	  fi; \
	  rm -rf "$$SBX_REG"; \
	  trap - EXIT; \
	fi; \
	./build/alien-harness --self-test; \
	gc_out="$$(./build/alien-harness --gc-size 65536 --self-test)"; \
	printf '%s\n' "$$gc_out"; \
	printf '%s\n' "$$gc_out" | grep -q "Self-test summary: 30/30 passed"; \
	./build/rpc-e2e-test; \
	./build/redteam-cache-test; \
	./build/pit-unit-test; \
	./build/pit-gov-test; \
	./build/pit-intel-test; \
	./build/pit-flow-test; \
	./build/pit-diag-test; \
	./build/pit-evidence-test; \
	./build/pit-codegraph-test; \
	./build/pit-codegraph-test --gc-size 65536; \
	./build/redteam-intensive-test; \
	./build/redteam-intensive-test --gc-size 65536

# Run measured AlienDB WAL, BM25 recall, and live actor crash-recovery microbenchmarks.
bench: build
	./build/alien-harness --bench

# Run offline DeepSeek context-cache hit-rate and KV-simulator benchmarks (S1..S7).
bench-cache: build
	./build/alien-harness --bench-cache

PIT_JOBS ?= 8
PIT_MIN_SCORE ?= 9000
PIT_TARGET ?=

# Run alien-pit mutation testing across all 10 pure leaf libs (or single PIT_TARGET).
pit:
	@set -eu; \
	if [ ! -x "$(ALIEN_PIT)" ]; then \
	  echo "pit: missing alien-pit at $(ALIEN_PIT)" >&2; exit 1; \
	fi; \
	ALIEN_ABS="$$(cd "$(ALIEN_DIR)" && pwd -P)"; \
	OUT_FLAG="--out-elf"; \
	if [ "$$(uname -s)" = "Darwin" ] || printf '%s' "$(ALIEN_TARGET)" | grep -q "darwin"; then \
	  OUT_FLAG="--link-exe"; \
	fi; \
	run_pit() { \
	  t="$$1"; tf="$$2"; bin="$$3"; \
	  "$(ALIEN_PIT)" run --target "$$t" --jobs "$(PIT_JOBS)" --stage-dir . \
	    --min-score "$(PIT_MIN_SCORE)" \
	    --build-cmd "mkdir -p build && $$ALIEN_ABS/build/alien --no-cache --strict-types --lib-dir src/platform/posix --lib-dir src --lib-dir $$ALIEN_ABS/lib --file $$tf $$OUT_FLAG $$bin" \
	    --test-cmd "./$$bin"; \
	}; \
	if [ -n "$(PIT_TARGET)" ]; then \
	  case "$(PIT_TARGET)" in \
	    *principles*|*policy_engine*) run_pit "$(PIT_TARGET)" tests/pit_gov_test.aln build/pit-gov-test ;; \
	    *repo_map*|*patch_engine*) run_pit "$(PIT_TARGET)" tests/pit_intel_test.aln build/pit-intel-test ;; \
	    *loop_guard*|*workflow_ext*) run_pit "$(PIT_TARGET)" tests/pit_flow_test.aln build/pit-flow-test ;; \
	    *diag_engine*) run_pit "$(PIT_TARGET)" tests/pit_diag_test.aln build/pit-diag-test ;; \
	    *evidence_gate*) run_pit "$(PIT_TARGET)" tests/pit_evidence_test.aln build/pit-evidence-test ;; \
	    *codegraph*) run_pit "$(PIT_TARGET)" tests/pit_codegraph_test.aln build/pit-codegraph-test ;; \
	    *) run_pit "$(PIT_TARGET)" tests/pit_unit_test.aln build/pit-unit-test ;; \
	  esac; \
	else \
	  run_pit src/alien_harness/llm_cost.aln tests/pit_unit_test.aln build/pit-unit-test; \
	  run_pit src/alien_harness/principles.aln tests/pit_gov_test.aln build/pit-gov-test; \
	  run_pit src/alien_harness/policy_engine.aln tests/pit_gov_test.aln build/pit-gov-test; \
	  run_pit src/alien_harness/repo_map.aln tests/pit_intel_test.aln build/pit-intel-test; \
	  run_pit src/alien_harness/patch_engine.aln tests/pit_intel_test.aln build/pit-intel-test; \
	  run_pit src/alien_harness/loop_guard.aln tests/pit_flow_test.aln build/pit-flow-test; \
	  run_pit src/alien_harness/workflow_ext.aln tests/pit_flow_test.aln build/pit-flow-test; \
	  run_pit src/alien_harness/diag_engine.aln tests/pit_diag_test.aln build/pit-diag-test; \
	  run_pit src/alien_harness/evidence_gate.aln tests/pit_evidence_test.aln build/pit-evidence-test; \
	  run_pit src/alien_harness/codegraph.aln tests/pit_codegraph_test.aln build/pit-codegraph-test; \
	fi

# Remove compiled build artifacts.
clean:
	rm -rf build
