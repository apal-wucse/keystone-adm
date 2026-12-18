//******************************************************************************
// Copyright (c) 2018, The Regents of the University of California (Regents).
// All Rights Reserved. See LICENSE for license details.
//------------------------------------------------------------------------------
#include "enclave.h"
#include "adm.h"
#include "cpu.h"
#include "mprv.h"
#include "page.h"
#include "platform-hook.h"
#include "pmp.h"
#include <sbi/riscv_asm.h>
#include <sbi/riscv_locks.h>
#include <sbi/sbi_console.h>
#include <sbi/sbi_string.h>

#define ENCL_MAX 16

struct enclave enclaves[ENCL_MAX];
#define ENCLAVE_EXISTS(eid) (eid >= 0 && eid < ENCL_MAX && enclaves[eid].state >= 0)

static spinlock_t encl_lock = SPIN_LOCK_INITIALIZER;

extern void save_host_regs(void);
extern void restore_host_regs(void);
extern byte dev_public_key[PUBLIC_KEY_SIZE];

/****************************
 *
 * Enclave utility functions
 * Internal use by SBI calls
 *
 ****************************/

/* Internal function containing the core of the context switching
 * code to the enclave.
 *
 * Used by resume_enclave and run_enclave.
 *
 * Expects that eid has already been valided, and it is OK to run this enclave
 */
static inline void
context_switch_to_enclave(struct sbi_trap_regs* regs, enclave_id eid, int load_parameters) {
    /* save host context */
    swap_prev_state(&enclaves[eid].threads[0], regs, 1);
    swap_prev_mepc(&enclaves[eid].threads[0], regs, regs->mepc);
    swap_prev_mstatus(&enclaves[eid].threads[0], regs, regs->mstatus);

    uintptr_t interrupts = 0;
    csr_write(mideleg, interrupts);

    if (load_parameters) {
        // passing parameters for a first run
        regs->mepc = (uintptr_t)enclaves[eid].pa_params.dram_base -
                     4; // regs->mepc will be +4 before sbi_ecall_handler return
        regs->mstatus = (1 << MSTATUS_MPP_SHIFT);
        // $a1: (PA) DRAM base,
        regs->a1 = (uintptr_t)enclaves[eid].pa_params.dram_base;
        // $a2: (PA) DRAM size,
        regs->a2 = (uintptr_t)enclaves[eid].pa_params.dram_size;
        // $a3: (PA) kernel location,
        regs->a3 = (uintptr_t)enclaves[eid].pa_params.runtime_base;
        // $a4: (PA) user location,
        regs->a4 = (uintptr_t)enclaves[eid].pa_params.user_base;
        // $a5: (PA) freemem location,
        regs->a5 = (uintptr_t)enclaves[eid].pa_params.free_base;
        // $a6: (PA) utm base,
        regs->a6 = (uintptr_t)enclaves[eid].params.untrusted_ptr;
        // $a7: (size_t) utm size
        regs->a7 = (uintptr_t)enclaves[eid].params.untrusted_size;
        // $t1: (PA) adm base
        regs->t1 = (uintptr_t)enclaves[eid].params.additional_ptr;
        // $t2: (size_t) adm size
        regs->t2 = (uintptr_t)enclaves[eid].params.additional_size;

        // enclave will only have physical addresses in the first run
        csr_write(satp, 0);
    }

    switch_vector_enclave();

    // set PMP
    osm_pmp_set(PMP_NO_PERM);
    int memid;
    for (memid = 0; memid < ENCLAVE_REGIONS_MAX; memid++) {
        if (enclaves[eid].regions[memid].type == REGION_ADM) {
            pmp_set_keystone(enclaves[eid].regions[memid].pmp_rid, PMP_RW_PERM);
        } else if (enclaves[eid].regions[memid].type != REGION_INVALID) {
            pmp_set_keystone(enclaves[eid].regions[memid].pmp_rid, PMP_ALL_PERM);
        }
    }

    // Setup any platform specific defenses
    platform_switch_to_enclave(&(enclaves[eid]));
    cpu_enter_enclave_context(eid);
}

static inline void
context_switch_to_host(struct sbi_trap_regs* regs, enclave_id eid, int return_on_resume) {

    // set PMP
    int memid;
    for (memid = 0; memid < ENCLAVE_REGIONS_MAX; memid++) {
        if (enclaves[eid].regions[memid].type == REGION_ADM) {
            AdmProtect default_perm  = enclaves[eid].adm_default_protection;
            AdmShareTypes share_type = enclaves[eid].adm_state_info.share;
            if (default_perm == DEFAULT_READ) {
                if (share_type == ADM_SHARE_RW) {
                    // read/write share
                    pmp_set_global(enclaves[eid].regions[memid].pmp_rid, PMP_RW_PERM);
                } else if (share_type == ADM_SHARE_RONLY) {
                    // assume another harts already have read-only permission. remove write
                    // permission from only enclave hart.
                    pmp_set_keystone(enclaves[eid].regions[memid].pmp_rid, PMP_R);
                } else { // ADM_SHARE_NONE or invalid type
                    // fallback to default
                    enclaves[eid].adm_state_info.share = ADM_SHARE_RONLY;
                    pmp_set_keystone(enclaves[eid].regions[memid].pmp_rid, PMP_R);
                }
            } else if (default_perm == DEFAULT_NOPERM) {
                if (share_type == ADM_SHARE_RW) {
                    // read/write share
                    pmp_set_global(enclaves[eid].regions[memid].pmp_rid, PMP_RW_PERM);
                } else if (share_type == ADM_SHARE_RONLY) {
                    // read-only share
                    pmp_set_global(enclaves[eid].regions[memid].pmp_rid, PMP_R);
                } else if (share_type == ADM_SHARE_NONE) {
                    // assume another harts have no permission. remove all permission from only
                    // enclave hart.
                    pmp_set_keystone(enclaves[eid].regions[memid].pmp_rid, PMP_NO_PERM);
                } else {
                    // fallback to default
                    enclaves[eid].adm_state_info.share = ADM_SHARE_NONE;
                    pmp_set_keystone(enclaves[eid].regions[memid].pmp_rid, PMP_NO_PERM);
                }
            } else {
                // fallback to no permission
                // may not be reached here
                enclaves[eid].adm_state_info.share = ADM_SHARE_NONE;
                pmp_set_global(enclaves[eid].regions[memid].pmp_rid, PMP_NO_PERM);
            }
        } else if (enclaves[eid].regions[memid].type != REGION_INVALID) {
            pmp_set_keystone(enclaves[eid].regions[memid].pmp_rid, PMP_NO_PERM);
        }
    }
    osm_pmp_set(PMP_ALL_PERM);

    uintptr_t interrupts = MIP_SSIP | MIP_STIP | MIP_SEIP;
    csr_write(mideleg, interrupts);

    /* restore host context */
    swap_prev_state(&enclaves[eid].threads[0], regs, return_on_resume);
    swap_prev_mepc(&enclaves[eid].threads[0], regs, regs->mepc);
    swap_prev_mstatus(&enclaves[eid].threads[0], regs, regs->mstatus);

    switch_vector_host();

    uintptr_t pending = csr_read(mip);

    if (pending & MIP_MTIP) {
        csr_clear(mip, MIP_MTIP);
        csr_set(mip, MIP_STIP);
    }
    if (pending & MIP_MSIP) {
        csr_clear(mip, MIP_MSIP);
        csr_set(mip, MIP_SSIP);
    }
    if (pending & MIP_MEIP) {
        csr_clear(mip, MIP_MEIP);
        csr_set(mip, MIP_SEIP);
    }

    // Reconfigure platform specific defenses
    platform_switch_from_enclave(&(enclaves[eid]));

    cpu_exit_enclave_context();

    return;
}

// TODO: This function is externally used.
// refactoring needed
/*
 * Init all metadata as needed for keeping track of enclaves
 * Called once by the SM on startup
 */
void enclave_init_metadata() {
    enclave_id eid;
    int i = 0;

    /* Assumes eids are incrementing values, which they are for now */
    for (eid = 0; eid < ENCL_MAX; eid++) {
        enclaves[eid].state = INVALID;

        // Clear out regions
        for (i = 0; i < ENCLAVE_REGIONS_MAX; i++) {
            enclaves[eid].regions[i].type = REGION_INVALID;
        }

        // Initialize ADM validation info
        enclaves[eid].adm_default_protection = DEFAULT_NOPERM;
        enclaves[eid].adm_state_info.share =
            ADM_SHARE_RW; // validation is hooked when ADM_SHARE_RW is set.
        for (i = 0; i < ADM_SLOT_MAX; i++)
            // invalidate
            enclaves[eid].adm_state_info.type_info[i] = (AdmTypeInfo){ADM_UID_UNUSED, TYPE_NONE, 0};

        /* Fire all platform specific init for each enclave */
        platform_init_enclave(&(enclaves[eid]));
    }
}

static unsigned long clean_enclave_memory(uintptr_t utbase, uintptr_t utsize) {

    // This function is quite temporary. See issue #38

    // Zero out the untrusted memory region, since it may be in
    // indeterminate state.
    sbi_memset((void*)utbase, 0, utsize);

    return SBI_ERR_SM_ENCLAVE_SUCCESS;
}

static unsigned long encl_alloc_eid(enclave_id* _eid) {
    enclave_id eid;

    spin_lock(&encl_lock);

    for (eid = 0; eid < ENCL_MAX; eid++) {
        if (enclaves[eid].state == INVALID) {
            break;
        }
    }
    if (eid != ENCL_MAX)
        enclaves[eid].state = ALLOCATED;

    spin_unlock(&encl_lock);

    if (eid != ENCL_MAX) {
        *_eid = eid;
        return SBI_ERR_SM_ENCLAVE_SUCCESS;
    } else {
        return SBI_ERR_SM_ENCLAVE_NO_FREE_RESOURCE;
    }
}

static unsigned long encl_free_eid(enclave_id eid) {
    spin_lock(&encl_lock);
    enclaves[eid].state = INVALID;
    spin_unlock(&encl_lock);
    return SBI_ERR_SM_ENCLAVE_SUCCESS;
}

/* Clear what create_enclave writes to the entry of eid, before the eid is
 * freed: the next create_enclave on this eid writes regions[2] and the ADM
 * fields only for an enclave with an ADM, and must not find old values. */
static void clear_enclave_metadata(enclave_id eid) {
    int i;

    enclaves[eid].encl_satp = 0;
    enclaves[eid].n_thread  = 0;
    enclaves[eid].params    = (struct runtime_va_params_t){0};
    enclaves[eid].pa_params = (struct runtime_pa_params){0};
    for (i = 0; i < ENCLAVE_REGIONS_MAX; i++) {
        enclaves[eid].regions[i].type = REGION_INVALID;
    }

    enclaves[eid].adm_default_protection = DEFAULT_NOPERM;
    enclaves[eid].adm_state_info.share   = ADM_SHARE_NONE;
    for (i = 0; i < ADM_SLOT_MAX; i++)
        enclaves[eid].adm_state_info.type_info[i] = (AdmTypeInfo){ADM_UID_UNUSED, TYPE_NONE, 0};
}

int get_enclave_region_index(enclave_id eid, enum enclave_region_type type) {
    size_t i;
    for (i = 0; i < ENCLAVE_REGIONS_MAX; i++) {
        if (enclaves[eid].regions[i].type == type) {
            return i;
        }
    }
    // No such region for this enclave
    return -1;
}

uintptr_t get_enclave_region_size(enclave_id eid, int memid) {
    if (0 <= memid && memid < ENCLAVE_REGIONS_MAX)
        return pmp_region_get_size(enclaves[eid].regions[memid].pmp_rid);

    return 0;
}

uintptr_t get_enclave_region_base(enclave_id eid, int memid) {
    if (0 <= memid && memid < ENCLAVE_REGIONS_MAX)
        return pmp_region_get_addr(enclaves[eid].regions[memid].pmp_rid);

    return 0;
}

// TODO: This function is externally used by sm-sbi.c.
// Change it to be internal (remove from the enclave.h and make static)
/* Internal function enforcing a copy source is from the untrusted world.
 * Does NOT do verification of dest, assumes caller knows what that is.
 * Dest should be inside the SM memory.
 */
unsigned long copy_enclave_create_args(uintptr_t src, struct keystone_sbi_create* dest) {

    int region_overlap = copy_to_sm(dest, src, sizeof(struct keystone_sbi_create));

    if (region_overlap)
        return SBI_ERR_SM_ENCLAVE_REGION_OVERLAPS;
    else
        return SBI_ERR_SM_ENCLAVE_SUCCESS;
}

/* copies data from enclave, source must be inside EPM */
static unsigned long
copy_enclave_data(struct enclave* enclave, void* dest, uintptr_t source, size_t size) {

    int illegal = copy_to_sm(dest, source, size);

    if (illegal)
        return SBI_ERR_SM_ENCLAVE_ILLEGAL_ARGUMENT;
    else
        return SBI_ERR_SM_ENCLAVE_SUCCESS;
}

/* copies data into enclave, destination must be inside EPM */
static unsigned long
copy_enclave_report(struct enclave* enclave, uintptr_t dest, struct report* source) {

    int illegal = copy_from_sm(dest, source, sizeof(struct report));

    if (illegal)
        return SBI_ERR_SM_ENCLAVE_ILLEGAL_ARGUMENT;
    else
        return SBI_ERR_SM_ENCLAVE_SUCCESS;
}

static int is_create_args_valid(struct keystone_sbi_create* args) {
    uintptr_t epm_start, epm_end;

    /* printm("[create args info]: \r\n\tepm_addr: %llx\r\n\tepmsize:
     * %llx\r\n\tutm_addr: %llx\r\n\tutmsize: %llx\r\n\truntime_addr:
     * %llx\r\n\tuser_addr: %llx\r\n\tfree_addr: %llx\r\n", */
    /*        args->epm_region.paddr, */
    /*        args->epm_region.size, */
    /*        args->utm_region.paddr, */
    /*        args->utm_region.size, */
    /*        args->runtime_paddr, */
    /*        args->user_paddr, */
    /*        args->free_paddr); */

    // check if physical addresses are valid
    if (args->epm_region.size <= 0)
        return 0;

    // check if overflow
    if (args->epm_region.paddr >= args->epm_region.paddr + args->epm_region.size)
        return 0;
    if (args->utm_region.paddr >= args->utm_region.paddr + args->utm_region.size)
        return 0;
    if (args->adm_region.paddr != 0 && args->adm_region.size != 0) {
        if (args->adm_region.paddr >= args->adm_region.paddr + args->adm_region.size)
            return 0;
    }

    epm_start = args->epm_region.paddr;
    epm_end   = args->epm_region.paddr + args->epm_region.size;

    // check if physical addresses are in the range
    if (args->runtime_paddr < epm_start || args->runtime_paddr >= epm_end)
        return 0;
    if (args->user_paddr < epm_start || args->user_paddr >= epm_end)
        return 0;
    if (args->free_paddr < epm_start || args->free_paddr > epm_end)
        // note: free_paddr == epm_end if there's no free memory
        return 0;

    // check the order of physical addresses
    if (args->runtime_paddr > args->user_paddr)
        return 0;
    if (args->user_paddr > args->free_paddr)
        return 0;

    return 1;
}

/*********************************
 *
 * Enclave SBI functions
 * These are exposed to S-mode via the sm-sbi interface
 *
 *********************************/

/* This handles creation of a new enclave, based on arguments provided
 * by the untrusted host.
 *
 * This may fail if: it cannot allocate PMP regions, EIDs, etc
 */
unsigned long create_enclave(unsigned long* eidptr, struct keystone_sbi_create create_args) {
    /* EPM, ADM and UTM parameters */
    uintptr_t base      = create_args.epm_region.paddr;
    size_t size         = create_args.epm_region.size;
    uintptr_t utbase    = create_args.utm_region.paddr;
    size_t utsize       = create_args.utm_region.size;
    uintptr_t admbase   = create_args.adm_region.paddr;
    size_t admsize      = create_args.adm_region.size;
    uint8_t adm_enabled = (admbase != 0 && admsize != 0);

    enclave_id eid;
    unsigned long ret;
    int region, shared_region, adm_region;

    /* Runtime parameters */
    if (!is_create_args_valid(&create_args))
        return SBI_ERR_SM_ENCLAVE_ILLEGAL_ARGUMENT;

    /* set va params */
    struct runtime_va_params_t params = create_args.params;
    struct runtime_pa_params pa_params;
    pa_params.dram_base       = base;
    pa_params.dram_size       = size;
    pa_params.runtime_base    = create_args.runtime_paddr;
    pa_params.user_base       = create_args.user_paddr;
    pa_params.free_base       = create_args.free_paddr;
    pa_params.untrusted_ptr   = utbase;
    pa_params.untrusted_size  = utsize;
    pa_params.additional_ptr  = admbase;
    pa_params.additional_size = admsize;

    // allocate eid
    ret = SBI_ERR_SM_ENCLAVE_NO_FREE_RESOURCE;
    if (encl_alloc_eid(&eid) != SBI_ERR_SM_ENCLAVE_SUCCESS)
        goto error;

    // create a PMP region bound to the enclave
    ret = SBI_ERR_SM_ENCLAVE_PMP_FAILURE;
    if (pmp_region_init_atomic(base, size, PMP_PRI_ANY, &region, 0))
        goto free_encl_idx;

    // create a PMP region bound to the additional data memory
    if (adm_enabled && pmp_region_init_atomic(admbase, admsize, PMP_PRI_ANY, &adm_region, 0))
        goto free_region;

    // create PMP region for shared memory
    if (pmp_region_init_atomic(utbase, utsize, PMP_PRI_BOTTOM, &shared_region, 0))
        goto free_adm_region;

    // set pmp registers for private region (not shared)
    if (pmp_set_global(region, PMP_NO_PERM))
        goto free_shared_region;

    if (adm_enabled) {
        switch (create_args.adm_protection) {
        case DEFAULT_READ: // default readable
            if (pmp_set_global(adm_region, PMP_R))
                goto unset_region;
            break;
        case DEFAULT_NOPERM: // default no permission
            if (pmp_set_global(adm_region, PMP_NO_PERM))
                goto unset_region;
            break;
        default: // invalid value provided
            goto unset_region;
        }
    }

    // cleanup some memory regions for sanity See issue #38
    clean_enclave_memory(utbase, utsize);

    // initialize enclave metadata
    enclaves[eid].eid = eid;

    enclaves[eid].regions[0].pmp_rid = region;
    enclaves[eid].regions[0].type    = REGION_EPM;
    enclaves[eid].regions[1].pmp_rid = shared_region;
    enclaves[eid].regions[1].type    = REGION_UTM;
    if (adm_enabled) {
        enclaves[eid].regions[2].pmp_rid     = adm_region;
        enclaves[eid].regions[2].type        = REGION_ADM;
        enclaves[eid].adm_default_protection = create_args.adm_protection;
    }
#if __riscv_xlen == 32
    enclaves[eid].encl_satp = ((base >> RISCV_PGSHIFT) | (SATP_MODE_SV32 << HGATP_MODE_SHIFT));
#else
    enclaves[eid].encl_satp = ((base >> RISCV_PGSHIFT) | (SATP_MODE_SV39 << HGATP_MODE_SHIFT));
#endif
    enclaves[eid].n_thread  = 0;
    enclaves[eid].params    = params;
    enclaves[eid].pa_params = pa_params;

    /* Init enclave state (regs etc) */
    clean_state(&enclaves[eid].threads[0]);

    /* Initialize ADM information */
    if (adm_enabled) {
        enclaves[eid].adm_state_info.share = ADM_SHARE_RW; // enable validation on first run
        for (int i = 0; i < ADM_SLOT_MAX; i++)
            enclaves[eid].adm_state_info.type_info[i] =
                create_args.type_info[i]; // initial type info
    }

    /* Platform create happens as the last thing before hashing/etc since
       it may modify the enclave struct */
    ret = platform_create_enclave(&enclaves[eid]);
    if (ret)
        goto clear_metadata;

    /* Validate memory, prepare hash and signature for attestation */
    spin_lock(&encl_lock); // FIXME This should error for second enter.
    ret = validate_and_hash_enclave(&enclaves[eid]);
    /* The enclave is fresh if it has been validated and hashed but not run yet. */
    if (ret)
        goto unlock;

    enclaves[eid].state = FRESH;
    /* EIDs are unsigned int in size, copy via simple copy */
    *eidptr = eid;

    spin_unlock(&encl_lock);
    return SBI_ERR_SM_ENCLAVE_SUCCESS;

unlock:
    spin_unlock(&encl_lock);
    // free_platform:
    platform_destroy_enclave(&enclaves[eid]);
clear_metadata:
    clear_enclave_metadata(eid);
    // unset_adm_region:
    if (adm_enabled) {
        pmp_unset_global(adm_region);
    }
unset_region:
    pmp_unset_global(region);
free_shared_region:
    pmp_region_free_atomic(shared_region);
free_adm_region:
    if (adm_enabled) {
        pmp_region_free_atomic(adm_region);
    }
free_region:
    pmp_region_free_atomic(region);
free_encl_idx:
    encl_free_eid(eid);
error:
    return ret;
}

/* the caller has set the state to DESTROYING */
static void destroy_enclave_body(enclave_id eid) {
    // 0. Let the platform specifics do cleanup/modifications
    platform_destroy_enclave(&enclaves[eid]);

    // 1. clear all the data in the enclave pages
    // requires no lock (single runner)
    int i;
    void* base;
    size_t size;
    region_id rid;
    for (i = 0; i < ENCLAVE_REGIONS_MAX; i++) {
        if (enclaves[eid].regions[i].type == REGION_INVALID ||
            enclaves[eid].regions[i].type == REGION_UTM)
            continue;
        // 1.a Clear all pages
        rid  = enclaves[eid].regions[i].pmp_rid;
        base = (void*)pmp_region_get_addr(rid);
        size = (size_t)pmp_region_get_size(rid);
        sbi_memset((void*)base, 0, size);

        // 1.b free pmp region
        pmp_unset_global(rid);
        pmp_region_free_atomic(rid);
    }

    // 2. free pmp region for UTM
    rid = get_enclave_region_index(eid, REGION_UTM);
    if (rid != -1)
        pmp_region_free_atomic(enclaves[eid].regions[rid].pmp_rid);

    clear_enclave_metadata(eid);

    // 3. release eid
    encl_free_eid(eid);
}

/*
 * Fully destroys an enclave
 * Deallocates EID, clears epm, etc
 * Fails only if the enclave isn't running.
 */
unsigned long destroy_enclave(enclave_id eid) {
    int destroyable;

    spin_lock(&encl_lock);
    /* Reject DESTROYING and ALLOCATED: only FRESH or STOPPED can be destroyed */
    destroyable =
        (ENCLAVE_EXISTS(eid) && (enclaves[eid].state == FRESH || enclaves[eid].state == STOPPED));
    /* update the enclave state first so that
     * no SM can run the enclave any longer */
    if (destroyable)
        enclaves[eid].state = DESTROYING;
    spin_unlock(&encl_lock);

    if (!destroyable)
        return SBI_ERR_SM_ENCLAVE_NOT_DESTROYABLE;

    destroy_enclave_body(eid);

    return SBI_ERR_SM_ENCLAVE_SUCCESS;
}

/* destroy on validation failure; the enclave is RUNNING and entered by this hart only */
static unsigned long fail_validation(enclave_id eid, AdmValidationError err) {
    pr_adm_validation_err(err);

    spin_lock(&encl_lock);
    enclaves[eid].state = DESTROYING;
    spin_unlock(&encl_lock);

    destroy_enclave_body(eid);

    return SBI_ERR_SM_ENCLAVE_ADM_ILLEGAL_DATA;
}

unsigned long run_enclave(struct sbi_trap_regs* regs, enclave_id eid) {
    int runable;

    spin_lock(&encl_lock);
    runable = (ENCLAVE_EXISTS(eid) && enclaves[eid].state == FRESH);
    if (runable) {
        enclaves[eid].state = RUNNING;
        enclaves[eid].n_thread++;
    }

    spin_unlock(&encl_lock);

    if (!runable) {
        return SBI_ERR_SM_ENCLAVE_NOT_FRESH;
    }

    /* Validate ADM */
    region_id adm_memid      = get_enclave_region_index(eid, REGION_ADM);
    AdmShareTypes share_type = enclaves[eid].adm_state_info.share;
    if (adm_memid >= 0) {
        if (share_type == ADM_SHARE_RW) { // ADM enabled and validation enabled
            AdmValidationError ret;
            uintptr_t adm_start = get_enclave_region_base(eid, adm_memid);
            uintptr_t adm_size  = get_enclave_region_size(eid, adm_memid);

            ret = validate_adm_regions(adm_start, adm_size, enclaves[eid].adm_state_info.type_info);
            if (ret != ADM_VALID)
                return fail_validation(eid, ret);

            // reset validation info
            enclaves[eid].adm_state_info.share = ADM_SHARE_NONE;
            for (int i = 0; i < ADM_SLOT_MAX; i++)
                enclaves[eid].adm_state_info.type_info[i] =
                    (AdmTypeInfo){ADM_UID_UNUSED, TYPE_NONE, 0};
        } else { // share state must be ADM_SHARE_RW before running
            return SBI_ERR_SM_ENCLAVE_NOT_FRESH;
        }
    }

    // Enclave is OK to run, context switch to it
    context_switch_to_enclave(regs, eid, 1);

    return SBI_ERR_SM_ENCLAVE_SUCCESS;
}

static void finish_stop(enclave_id eid) {
    spin_lock(&encl_lock);
    if (enclaves[eid].state == STOPPING)
        enclaves[eid].state = STOPPED;
    spin_unlock(&encl_lock);
}

unsigned long exit_enclave(struct sbi_trap_regs* regs, enclave_id eid) {
    int exitable;

    spin_lock(&encl_lock);
    exitable = enclaves[eid].state == RUNNING;
    if (exitable) {
        enclaves[eid].n_thread--;
        if (enclaves[eid].n_thread == 0)
            enclaves[eid].state = STOPPING;
    }
    spin_unlock(&encl_lock);

    if (!exitable)
        return SBI_ERR_SM_ENCLAVE_NOT_RUNNING;

    context_switch_to_host(regs, eid, 0);
    finish_stop(eid);

    return SBI_ERR_SM_ENCLAVE_SUCCESS;
}

unsigned long stop_enclave(struct sbi_trap_regs* regs, uint64_t request, enclave_id eid) {
    int stoppable;
    AdmProtect default_perm;

    spin_lock(&encl_lock);
    stoppable = enclaves[eid].state == RUNNING;
    if (stoppable) {
        enclaves[eid].n_thread--;
        if (enclaves[eid].n_thread == 0)
            enclaves[eid].state = STOPPING;
    }
    default_perm = enclaves[eid].adm_default_protection;
    if (default_perm == DEFAULT_NOPERM) {
        enclaves[eid].adm_state_info.share = ADM_SHARE_NONE;
    } else if (default_perm == DEFAULT_READ) {
        enclaves[eid].adm_state_info.share = ADM_SHARE_RONLY;
    } else {
        spin_unlock(&encl_lock);
        return SBI_ERR_SM_ENCLAVE_ADM_ILLEGAL_DATA;
    }
    spin_unlock(&encl_lock);

    if (!stoppable)
        return SBI_ERR_SM_ENCLAVE_NOT_RUNNING;

    context_switch_to_host(regs, eid, request == STOP_EDGE_CALL_HOST);
    finish_stop(eid);

    switch (request) {
    case (STOP_TIMER_INTERRUPT):
        return SBI_ERR_SM_ENCLAVE_INTERRUPTED;
    case (STOP_EDGE_CALL_HOST):
        return SBI_ERR_SM_ENCLAVE_EDGE_CALL_HOST;
    default:
        return SBI_ERR_SM_ENCLAVE_UNKNOWN_ERROR;
    }
}

unsigned long stop_enclave_with_share(
    struct sbi_trap_regs* regs, enclave_id eid, struct adm_type_info* type_info,
    unsigned long count, unsigned long share_type) {
    int stoppable;

    /* Validate every argument before touching the enclave state: an error
     * returned after the state has been changed leaves the enclave running
     * while the SM records it as STOPPED. */
    if (count > ADM_SLOT_MAX)
        return SBI_ERR_SM_ENCLAVE_ILLEGAL_ARGUMENT;
    if (share_type != ADM_SHARE_NONE && share_type != ADM_SHARE_RONLY && share_type != ADM_SHARE_RW)
        return SBI_ERR_SM_ENCLAVE_ILLEGAL_ARGUMENT;
    /* r/w share w/o validation info */
    if (share_type == ADM_SHARE_RW && !type_info)
        return SBI_ERR_SM_ENCLAVE_ILLEGAL_ARGUMENT;

    spin_lock(&encl_lock);
    stoppable = enclaves[eid].state == RUNNING;
    if (!stoppable) {
        spin_unlock(&encl_lock);
        return SBI_ERR_SM_ENCLAVE_NOT_RUNNING;
    }

    enclaves[eid].n_thread--;
    if (enclaves[eid].n_thread == 0)
        enclaves[eid].state = STOPPING;

    enclaves[eid].adm_state_info.share = share_type;

    // set assumed data types, replacing all the previous ones
    for (unsigned long i = 0; i < ADM_SLOT_MAX; i++) {
        if (type_info && i < count)
            enclaves[eid].adm_state_info.type_info[i] = type_info[i];
        else
            enclaves[eid].adm_state_info.type_info[i] = (AdmTypeInfo){ADM_UID_UNUSED, TYPE_NONE, 0};
    }
    spin_unlock(&encl_lock);

    context_switch_to_host(regs, eid, 1);
    finish_stop(eid);

    return SBI_ERR_SM_ENCLAVE_EDGE_CALL_HOST;
}

unsigned long resume_enclave(struct sbi_trap_regs* regs, enclave_id eid) {
    int resumable;

    spin_lock(&encl_lock);
    resumable =
        (ENCLAVE_EXISTS(eid) &&
         (enclaves[eid].state == RUNNING || enclaves[eid].state == STOPPED) &&
         enclaves[eid].n_thread < MAX_ENCL_THREADS);

    if (!resumable) {
        spin_unlock(&encl_lock);
        return SBI_ERR_SM_ENCLAVE_NOT_RESUMABLE;
    } else {
        enclaves[eid].n_thread++;
        enclaves[eid].state = RUNNING;
    }

    spin_unlock(&encl_lock);

    /* Validate ADM */
    region_id adm_memid      = get_enclave_region_index(eid, REGION_ADM);
    AdmProtect default_perm  = enclaves[eid].adm_default_protection;
    AdmShareTypes share_type = enclaves[eid].adm_state_info.share;
    if (adm_memid >= 0) {
        // restore default permission
        if (default_perm == DEFAULT_READ) {
            if (share_type == ADM_SHARE_RW) {
                int rid = enclaves[eid].regions[adm_memid].pmp_rid;
                pmp_set_global(rid, PMP_R);
            }
        } else if (default_perm == DEFAULT_NOPERM) {
            if (share_type == ADM_SHARE_RW || share_type == ADM_SHARE_RONLY) {
                int rid = enclaves[eid].regions[adm_memid].pmp_rid;
                pmp_set_global(rid, PMP_NO_PERM);
            }
        }
        // validate if needed
        if (share_type == ADM_SHARE_RW) {
            AdmValidationError ret;
            uintptr_t adm_start = get_enclave_region_base(eid, adm_memid);
            uintptr_t adm_size  = get_enclave_region_size(eid, adm_memid);
            ret = validate_adm_regions(adm_start, adm_size, enclaves[eid].adm_state_info.type_info);
            if (ret != ADM_VALID)
                return fail_validation(eid, ret);

            // reset validation info
            enclaves[eid].adm_state_info.share = ADM_SHARE_NONE;
            for (int i = 0; i < ADM_SLOT_MAX; i++)
                enclaves[eid].adm_state_info.type_info[i] =
                    (AdmTypeInfo){ADM_UID_UNUSED, TYPE_NONE, 0};
        } else if (share_type == ADM_SHARE_RONLY) {
            // reset share state
            enclaves[eid].adm_state_info.share = ADM_SHARE_NONE;
            for (int i = 0; i < ADM_SLOT_MAX; i++)
                enclaves[eid].adm_state_info.type_info[i] =
                    (AdmTypeInfo){ADM_UID_UNUSED, TYPE_NONE, 0};
        }
    }

    // Enclave is OK to resume, context switch to it
    context_switch_to_enclave(regs, eid, 0);

    return SBI_ERR_SM_ENCLAVE_SUCCESS;
}

unsigned long attest_enclave(uintptr_t report_ptr, uintptr_t data, uintptr_t size, enclave_id eid) {
    int attestable;
    struct report report;
    int ret;

    if (size > ATTEST_DATA_MAXLEN)
        return SBI_ERR_SM_ENCLAVE_ILLEGAL_ARGUMENT;

    spin_lock(&encl_lock);
    attestable = (ENCLAVE_EXISTS(eid) && (enclaves[eid].state >= FRESH));

    if (!attestable) {
        ret = SBI_ERR_SM_ENCLAVE_NOT_INITIALIZED;
        goto err_unlock;
    }

    /* copy data to be signed */
    ret                     = copy_enclave_data(&enclaves[eid], report.enclave.data, data, size);
    report.enclave.data_len = size;

    if (ret) {
        ret = SBI_ERR_SM_ENCLAVE_NOT_ACCESSIBLE;
        goto err_unlock;
    }

    spin_unlock(&encl_lock); // Don't need to wait while signing, which might
                             // take some time

    sbi_memcpy(report.dev_public_key, dev_public_key, PUBLIC_KEY_SIZE);
    sbi_memcpy(report.sm.hash, sm_hash, MDSIZE);
    sbi_memcpy(report.sm.public_key, sm_public_key, PUBLIC_KEY_SIZE);
    sbi_memcpy(report.sm.signature, sm_signature, SIGNATURE_SIZE);
    sbi_memcpy(report.enclave.hash, enclaves[eid].hash, MDSIZE);
    sm_sign(
        report.enclave.signature, &report.enclave,
        sizeof(struct enclave_report) - SIGNATURE_SIZE - ATTEST_DATA_MAXLEN + size);

    spin_lock(&encl_lock);

    /* copy report to the enclave */
    ret = copy_enclave_report(&enclaves[eid], report_ptr, &report);

    if (ret) {
        ret = SBI_ERR_SM_ENCLAVE_ILLEGAL_ARGUMENT;
        goto err_unlock;
    }

    ret = SBI_ERR_SM_ENCLAVE_SUCCESS;

err_unlock:
    spin_unlock(&encl_lock);
    return ret;
}

static int is_in_enclave_epm(enclave_id eid, uintptr_t addr, size_t len) {
    int memid      = get_enclave_region_index(eid, REGION_EPM);
    uintptr_t base = get_enclave_region_base(eid, memid);
    uintptr_t size = get_enclave_region_size(eid, memid);

    return memid >= 0 && addr >= base && len <= size && addr - base <= size - len;
}

unsigned long
get_sealing_key(uintptr_t sealing_key, uintptr_t key_ident, size_t key_ident_size, enclave_id eid) {
    struct sealing_key* key_struct = (struct sealing_key*)sealing_key;
    int ret;

    /* The addresses are physical and are accessed in M-mode: both buffers
     * must be inside the EPM of the calling enclave. */
    if (key_ident_size > SEALING_KEY_IDENT_MAXLEN ||
        !is_in_enclave_epm(eid, sealing_key, sizeof(struct sealing_key)) ||
        !is_in_enclave_epm(eid, key_ident, key_ident_size))
        return SBI_ERR_SM_ENCLAVE_ILLEGAL_ARGUMENT;

    /* derive key */
    ret = sm_derive_sealing_key(
        (unsigned char*)key_struct->key, (const unsigned char*)key_ident, key_ident_size,
        (const unsigned char*)enclaves[eid].hash);
    if (ret)
        return SBI_ERR_SM_ENCLAVE_UNKNOWN_ERROR;

    /* sign derived key */
    sm_sign((void*)key_struct->signature, (void*)key_struct->key, SEALING_KEY_SIZE);

    return SBI_ERR_SM_ENCLAVE_SUCCESS;
}
