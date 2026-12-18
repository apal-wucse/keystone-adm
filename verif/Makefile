DOCS := MODEL MODEL.en PROOF PROOF.en SUMMARY SUMMARY.en
PDFS := $(addsuffix .pdf,$(DOCS))
PYTHON ?= python3

TYPST ?= typst
# Directory containing the IPAex fonts; set by the verif devshell
VERIF_FONTS_DIR ?= $(error VERIF_FONTS_DIR is not set; enter the verif devshell)
TYPST_FLAGS = --ignore-system-fonts --font-path "$(VERIF_FONTS_DIR)"

.PHONY: all docs check reach prove prove-figures cbmc check-cbmc clean
all: docs

docs: $(PDFS)

# warnings (e.g. a missing font) are errors
%.pdf: docs/%.typ docs/model.typ docs/rocq.typ
	@out=$$($(TYPST) compile $(TYPST_FLAGS) $< $@ 2>&1); st=$$?; \
	[ -z "$$out" ] || printf '%s\n' "$$out" >&2; \
	[ $$st -eq 0 ] && [ -z "$$out" ] || { rm -f $@; exit 1; }

# PROOF: the proofs of rocq/ADM.v and ADMRegions.v as figures of natural
# deduction; the figures are generated.  Without --no-pdf-tags the
# structure tree of the formulas takes three quarters of the file.
PROOF.pdf PROOF.en.pdf: docs/proof.typ docs/prooftree.typ docs/proof-gen.typ
PROOF.pdf PROOF.en.pdf: TYPST_FLAGS += --no-pdf-tags

docs/proof-gen.typ: docs/prooftree.py
	$(PYTHON) $< typ > $@

# SUMMARY: what rocq/ADM.v proves and how the proof is built.
SUMMARY.pdf SUMMARY.en.pdf: docs/summary.typ docs/proof-deps.typ

docs/proof-deps.typ: docs/prooftree.py
	$(PYTHON) $< deps > $@

# --- TLA+ model checking -----------------------------------------------------

TLC ?= tlc
TLC_FLAGS := -deadlock -workers auto
TLC_META := $(CURDIR)/tla/.tlc

REACH := Reach_ResumedAfterRWShare Reach_TwoEnclavesRunning \
	Reach_SharedVisibleToOtherEnclave Reach_PartialRevocation \
	Reach_ValidationFails

# Design model: both runs must report no error.
#   ADM.cfg        E1, E2 and L1-L10 (regions abstracted away)
#   ADMRegions.cfg the premises K1 and K2 (region placement, entry priority)
check:
	cd tla && $(TLC) $(TLC_FLAGS) -metadir $(TLC_META)/check -config ADM.cfg ADM.tla
	cd tla && $(TLC) $(TLC_FLAGS) -metadir $(TLC_META)/check-regions \
		-config ADMRegions.cfg ADMRegions.tla

# Reachability witnesses: TLC must report the named violation.
# One TLC run per witness, each stopping at its first violation.
# $(1) = module, $(2) = config, $(3) = witnesses, $(4) = optional PROPERTY
define run_reach
	@mkdir -p $(TLC_META); for r in $(3); do \
		cfg=$(TLC_META)/$(1)-$$r.cfg; \
		{ cat tla/$(2); printf '%s %s\n' '$(or $(4),INVARIANT)' $$r; } > $$cfg; \
		if (cd tla && $(TLC) $(TLC_FLAGS) -metadir $(TLC_META)/$(1)-$$r -config $$cfg $(1).tla) 2>&1 \
			| grep -Fq "$(if $(4),Action property,Invariant) $$r is violated."; then \
			echo "reached:     $$r"; \
		else \
			echo "NOT REACHED: $$r"; fail=1; \
		fi; \
	done; test -z "$$fail"
endef

reach:
	$(call run_reach,ADM,ADM_reach.cfg,$(REACH))

# --- Implementation model (ADMImpl.tla) ---------------------------------------

IMPL_FIXES := FixValidateFail FixStaleMeta FixNullRW FixShareType \
	FixDestroyGuard FixHartRestart FixNonRetSuspend FixStopping
REACH_IMPL := Reach_ResumedAfterRWShare Reach_RunsWhileHartStopped \
	Reach_ValidationFails Reach_RestartWhileShared Reach_StopSwitchPending \
	Reach_ResendWaits Reach_CreateFails
REACH_IMPL_STEPS := Reach_EmptyInitialEntry Reach_EmptyRWResume \
	Reach_ZeroRejectedWithEmptyMeta Reach_TwoRegionsAccepted \
	Reach_PartialMatchRejected Reach_DuplicateUIDRejected Reach_ShapeMismatchRejected \
	Reach_ReadOnlyResume Reach_ChangedPayloadAccepted
IMPL_ENV := TLC="$(TLC)" TLC_FLAGS="$(TLC_FLAGS)"

.PHONY: impl impl-original impl-ablation impl-restart impl-resend check-impl

# The code as it is: report which properties hold (a report, not a test;
# the counterexamples are in tla/.tlc/impl/<property>.log).
impl:
	$(IMPL_ENV) sh tla/run-props.sh $(CURDIR)/tla/ADMImpl.cfg $(TLC_META)/impl

# The same report for the code before any fix.
impl-original:
	$(IMPL_ENV) sh tla/run-props.sh $(CURDIR)/tla/ADMImplOriginal.cfg \
		$(TLC_META)/impl-original

# Attribution: starting from the fully fixed model, turn one Fix* off at a
# time and report the properties that break.
impl-ablation:
	@for f in $(IMPL_FIXES); do \
		d=$(TLC_META)/ablation/$$f; mkdir -p $$d; \
		sed "s/$$f = TRUE/$$f = FALSE/" tla/ADMImplFixed.cfg > $$d/base.cfg; \
		echo "=== without $$f"; \
		$(IMPL_ENV) sh tla/run-props.sh $$d/base.cfg $$d | grep -v '^holds' || true; \
	done

# Ways to fix #7, compared on the fully fixed model:
#   init        restore in sm_init(false) only (no re-send)
#   started     restore in an OpenSBI hook after STARTED (needs a patch),
#               non-retentive suspend allowed
# (init_resend with non-retentive suspend allowed is the ablation of
# FixNonRetSuspend above.)
impl-restart:
	@for v in init:TRUE started:FALSE; do \
		at=$${v%%:*}; nr=$${v##*:}; \
		d=$(TLC_META)/restart/$$at; mkdir -p $$d; \
		sed -e "s/RestoreAt = \"init_resend\"/RestoreAt = \"$$at\"/" \
		    -e "s/FixNonRetSuspend = TRUE/FixNonRetSuspend = $$nr/" \
		    tla/ADMImplFixed.cfg > $$d/base.cfg; \
		echo "=== RestoreAt = $$at, FixNonRetSuspend = $$nr"; \
		$(IMPL_ENV) sh tla/run-props.sh $$d/base.cfg $$d | grep -v '^holds' || true; \
	done

# Which harts the re-send of init_resend covers, compared on the fully
# fixed model (Resend = "mask"):
#   state       those START_PENDING when the loop looks at them (the first
#               version of the fix: a hart that becomes STARTED between the
#               read of the mask and the loop is missed)
#   atomic      pmp_set_global as one step (hides that race)
impl-resend:
	@for v in state atomic; do \
		d=$(TLC_META)/resend/$$v; mkdir -p $$d; \
		sed "s/Resend = \"mask\"/Resend = \"$$v\"/" tla/ADMImplFixed.cfg > $$d/base.cfg; \
		echo "=== Resend = $$v"; \
		$(IMPL_ENV) sh tla/run-props.sh $$d/base.cfg $$d | grep -v '^holds' || true; \
	done

# The fully fixed model: every property must hold, and the witnesses must
# be reached.
check-impl:
	cd tla && $(TLC) $(TLC_FLAGS) -metadir $(TLC_META)/check-impl-metadata \
		-config ADMImplMetadata.cfg ADMImpl.tla
	cd tla && $(TLC) $(TLC_FLAGS) -metadir $(TLC_META)/check-impl3 \
		-config ADMImplFixed3.cfg ADMImpl.tla
	cd tla && $(TLC) $(TLC_FLAGS) -metadir $(TLC_META)/check-impl2e \
		-config ADMImplFixed2E.cfg ADMImpl.tla
	$(call run_reach,ADMImpl,ADMImplFixed.cfg,$(REACH_IMPL))
	$(call run_reach,ADMImpl,ADMImplMetadata.cfg,$(REACH_IMPL_STEPS),PROPERTY)

# --- CBMC: validate_adm_regions -------------------------------------------------

CBMC ?= cbmc
CBMC_OUT := $(CURDIR)/cbmc/.out
CBMC_FLAGS := --function harness -I cbmc/stubs -I ../sm/src -D__riscv_xlen=64 \
	--unwind 17 --unwinding-assertions
CBMC_SAFETY := --pointer-check --bounds-check --pointer-overflow-check \
	--unsigned-overflow-check --signed-overflow-check
# bound on the number of regions in V2
N_MAX ?= 2
# loops of validate_adm_regions bounded by the number of regions (cbmc
# --show-loops); a stale list makes an unwinding assertion fail
CBMC_N_LOOPS := 1 3 4 5
CBMC_UNWIND_N = $(subst $(eval) ,$(comma),$(foreach l,$(CBMC_N_LOOPS),validate_adm_regions.$(l):$(shell echo $$(($(N_MAX) + 1)))))
comma := ,

# enclave-side library: regions before the operation, size of the buffer
LIB_N ?= 2
LIB_S ?= 336
# per-process cap; adm_set_bytes at 336 bytes peaks at about 11 GiB resident
LIB_MEMORY_GIB ?= 16
# cases checked at the same time (each may use up to the cap)
LIB_JOBS ?= 1
CBMC_LIB_LOOPS := $(foreach l,$(CBMC_N_LOOPS),validate_adm_regions.$(l)) adm_get_region.0 \
	adm_remove_region.0 adm_remove_region.1 adm_gen_type_info.0 adm_setup_new_hdr.0 harness.0
CBMC_LIB_REGION_UNWIND = $(subst $(eval) ,$(comma),$(foreach l,$(CBMC_LIB_LOOPS),$(l):$(shell echo $$(($(LIB_N) + 2)))))
CBMC_LIB_FLAGS := --function harness -I ../sdk/include/edge -I cbmc/stubs -I ../sm/src \
	-D__riscv_xlen=64 --unwind 17 --unwinding-assertions --slice-formula \
	--pointer-check --bounds-check --pointer-overflow-check
CBMC_LIB_SRC := cbmc/admlib.c cbmc/admlib_sm.c ../sdk/src/edge/adm.c ../sm/src/adm.c
CBMC_LIB_RUN = $(PYTHON) -B cbmc/run_lib.py $(CBMC_STRICT) --out "$(CBMC_OUT)" \
	--max-bytes $(LIB_S) --max-regions $(LIB_N) --memory-gib $(LIB_MEMORY_GIB) --jobs $(LIB_JOBS) \
	--region-unwind $(CBMC_LIB_REGION_UNWIND) \
	-- $(CBMC) $(CBMC_LIB_FLAGS) $(CBMC_LIB_SRC)

# number of allocations and frees in the PMP harness
K ?= 6
# OpenSBI headers, set by the verif devshell
OPENSBI_INCLUDE ?= $(error OPENSBI_INCLUDE is not set; enter the verif devshell)
CBMC_PMP_FLAGS = --function harness -I ../sm/src -I $(OPENSBI_INCLUDE) -D__riscv_xlen=64 \
	'-DTARGET_PLATFORM_HEADER="platform/generic/platform.h"' -DK=$(K) \
	--unwind 60 --unwinding-assertions

# entries of the enclave table in the H8 harness (16 and above: an id
# outside the table); all of them: H8_EIDS="$(seq -s ' ' 0 16) 4294967295"
H8_EIDS ?= 0 15 16
CBMC_H8_FLAGS = --function harness -I ../sm/src -I $(OPENSBI_INCLUDE) -D__riscv_xlen=64 \
	'-DTARGET_PLATFORM_HEADER="platform/generic/platform.h"' \
	--pointer-check --bounds-check --unwind 17 --unwinding-assertions
CBMC_H8_REACH := "a sealing key is derived" "a report is copied out" "an enclave is created" \
	"an enclave is destroyed" "an enclave stops with metadata" "a plugin copies a word out"
CBMC_TABLE_REACH := "a create with an ADM fails after the entry is written" \
	"an enclave is destroyed" "an enclave is destroyed on a failed validation"
CBMC_TABLE := "table: a free entry has no region and no ADM settings"

CBMC_RUN = $(PYTHON) cbmc/check_result.py $(CBMC_STRICT)
CBMC_MPRV_FLAGS := --function harness -I ../sm/src -I cbmc/stubs -D__riscv_xlen=64 \
	--unwind 82 --unwinding-assertions

# A report: the failed properties of each harness (logs in cbmc/.out).
#   v1   V1 for any S > 0: memory safety, no write, overflow, termination
#   v2   V2 (W1-W12) for at most N_MAX regions, a witness that a valid ADM
#        with N_MAX regions exists, and that metadata with a duplicated
#        uid is never accepted
#   lib  the enclave-side library on an ADM the SM accepts, with at most
#        LIB_N regions in LIB_S bytes: writes stay inside the ADM, the other
#        regions are kept, the SM accepts the result (add, set bytes,
#        remove, reset); witnesses that each operation takes effect
#   pmp  K1-K4 for the region allocator after K operations, and
#        witnesses that TOR and NAPOT regions and out-of-order frees are
#        covered
#   h8   H8 for every SBI function with arbitrary arguments: the SM touches
#        memory outside its own only through the MPRV copy, inside the EPM
#        of the caller, or inside a registered region; witnesses; the copy
#        loops of mprv.h; and a control: without the check of
#        get_sealing_key (qemu/unfix-15.patch) the harness must fail
#   table  K4 for the enclave table (h8.c -DTABLE): after any SBI
#        function, every free entry has no region and no ADM settings;
#        witnesses; and a control: without the cleanup of a failed create
#        (cbmc/unfix-17.patch) the harness must fail
.PHONY: check-cbmc-lib
check-cbmc check-cbmc-lib: CBMC_STRICT := --strict
check-cbmc-lib:
	@$(CBMC_LIB_RUN)

cbmc check-cbmc:
	@mkdir -p "$(CBMC_OUT)"
	@$(CBMC_RUN) "$(CBMC_OUT)/v1.log" -- $(CBMC) $(CBMC_FLAGS) $(CBMC_SAFETY) \
		cbmc/v1.c ../sm/src/adm.c
	@$(CBMC_RUN) "$(CBMC_OUT)/v2.log" -- $(CBMC) $(CBMC_FLAGS) -DN_MAX=$(N_MAX) \
		--unwindset $(CBMC_UNWIND_N) cbmc/v2.c ../sm/src/adm.c
	@$(CBMC_RUN) "$(CBMC_OUT)/v2-examples.log" -- $(CBMC) $(CBMC_FLAGS) $(CBMC_SAFETY) \
		cbmc/v2_examples.c ../sm/src/adm.c
	@$(CBMC_RUN) "$(CBMC_OUT)/v2-reach.log" --reach "valid ADM with N_MAX regions" -- \
		$(CBMC) $(CBMC_FLAGS) -DN_MAX=$(N_MAX) -DREACH --unwindset $(CBMC_UNWIND_N) \
		cbmc/v2.c ../sm/src/adm.c
	@$(CBMC_RUN) "$(CBMC_OUT)/v2-dup.log" -- $(CBMC) $(CBMC_FLAGS) -DN_MAX=$(N_MAX) \
		-DDUP_META --unwindset $(CBMC_UNWIND_N) cbmc/v2.c ../sm/src/adm.c
	@$(CBMC_LIB_RUN)
	@$(CBMC_RUN) "$(CBMC_OUT)/pmp.log" -- $(CBMC) $(CBMC_PMP_FLAGS) cbmc/pmp_regions.c
	@$(CBMC_RUN) "$(CBMC_OUT)/pmp-reach.log" --reach "a TOR region of PMP_PRI_ANY" \
		"a NAPOT region of PMP_PRI_ANY" "a free of a region other than the last allocated" -- \
		$(CBMC) $(CBMC_PMP_FLAGS) -DREACH cbmc/pmp_regions.c
	@for e in $(H8_EIDS); do \
		$(CBMC_RUN) "$(CBMC_OUT)/h8-$$e.log" -- $(CBMC) $(CBMC_H8_FLAGS) \
			-DEID=$$e cbmc/h8.c || exit $$?; \
	done
	@$(CBMC_RUN) "$(CBMC_OUT)/h8-reach.log" --reach $(CBMC_H8_REACH) -- \
		$(CBMC) $(CBMC_H8_FLAGS) -DREACH cbmc/h8.c
	@$(CBMC_RUN) "$(CBMC_OUT)/mprv.log" -- $(CBMC) $(CBMC_MPRV_FLAGS) cbmc/mprv.c
	@$(CBMC_RUN) "$(CBMC_OUT)/mprv-reach.log" --reach "an aligned copy" "an unaligned copy" -- \
		$(CBMC) $(CBMC_MPRV_FLAGS) -DREACH cbmc/mprv.c
	@mkdir -p "$(CBMC_OUT)/unfix15"
	@patch -s -p3 -o "$(CBMC_OUT)/unfix15/enclave.c" ../sm/src/enclave.c qemu/unfix-15.patch
	@$(CBMC_RUN) "$(CBMC_OUT)/h8-unfix.log" --control "seal: the key is written inside the EPM" -- \
		$(CBMC) -I "$(CBMC_OUT)/unfix15" $(CBMC_H8_FLAGS) cbmc/h8.c
	@for e in $(H8_EIDS); do \
		$(CBMC_RUN) "$(CBMC_OUT)/table-$$e.log" -- $(CBMC) $(CBMC_H8_FLAGS) \
			-DTABLE -DEID=$$e cbmc/h8.c || exit $$?; \
	done
	@$(CBMC_RUN) "$(CBMC_OUT)/table-reach.log" --reach $(CBMC_TABLE_REACH) -- \
		$(CBMC) $(CBMC_H8_FLAGS) -DTABLE -DREACH cbmc/h8.c
	@mkdir -p "$(CBMC_OUT)/unfix17"
	@patch -s -p3 -o "$(CBMC_OUT)/unfix17/enclave.c" ../sm/src/enclave.c cbmc/unfix-17.patch
	@$(CBMC_RUN) "$(CBMC_OUT)/table-unfix.log" --control $(CBMC_TABLE) -- \
		$(CBMC) -I "$(CBMC_OUT)/unfix17" $(CBMC_H8_FLAGS) -DTABLE cbmc/h8.c

# --- Rocq proofs ---------------------------------------------------------------

ROCQ ?= rocq
ROCQ_FLAGS := -Q rocq ADMVerif
ROCQ_LOG := rocq/.assumptions.log

rocq/%.vo: rocq/%.v
	$(ROCQ) compile $(ROCQ_FLAGS) $<

rocq/ADMRegions.vo: rocq/ADM.vo

# Design model: every property is proved for all reachable states, and no
# theorem depends on an axiom (each Print Assumptions reports "Closed").
#   ADM.v         E1, E2 and the intermediate properties L1-L10 (about 3 min)
#   ADMRegions.v  the premises K1 and K2
prove: rocq/ADM.vo rocq/ADMRegions.vo
	$(ROCQ) compile $(ROCQ_FLAGS) rocq/Assumptions.v > $(ROCQ_LOG)
	@cat $(ROCQ_LOG)
	@n=$$(grep -c '^Closed under the global context' $(ROCQ_LOG)); \
	 t=$$(grep -c '^Print Assumptions' rocq/Assumptions.v); \
	 test "$$n" = "$$t" || { echo "some theorem depends on an axiom"; exit 1; }

# The figures of PROOF.pdf as Rocq proofs: one lemma for each figure, with
# one tactic step for each inference.
#   FigADM.v      the definitions of ADM.v with the proofs of the figures in
#                 place of its own; the theorems of ADM.v follow, with no axiom
#   FigRegions.v  ADMRegions.v with the lemmas of its figures
FIG := rocq/.fig
prove-figures: rocq/ADM.vo
	@mkdir -p $(FIG)
	$(PYTHON) docs/prooftree.py rocq rocq/ADM.v rocq/ADMRegions.v $(FIG)
	cd $(FIG) && $(ROCQ) compile FigADM.v > adm.log 2>&1 || { tail adm.log; exit 1; }
	cd $(FIG) && $(ROCQ) compile -Q .. ADMVerif FigRegions.v > regions.log 2>&1 || { tail regions.log; exit 1; }
	@n=$$(grep -c '^Closed under the global context' $(FIG)/adm.log); \
	 t=$$(grep -c '^Print Assumptions' $(FIG)/FigADM.v); \
	 test "$$n" = "$$t" || { echo "some theorem depends on an axiom"; exit 1; }; \
	 echo "$$(cat $(FIG)/FigADM.v $(FIG)/FigRegions.v | grep -c '^Lemma fig') lemmas of the figures proved; $$n theorems closed"

clean:
	rm -f $(PDFS) docs/proof-gen.typ docs/proof-deps.typ
	rm -rf tla/.tlc cbmc/.out $(FIG)
	rm -f rocq/*.vo rocq/*.vok rocq/*.vos rocq/*.glob rocq/.*.aux $(ROCQ_LOG)
