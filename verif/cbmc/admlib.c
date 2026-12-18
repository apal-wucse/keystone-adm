/*
 * The enclave-side library (sdk/src/edge/adm.c) on an ADM the SM accepts
 * (MODEL.typ 6.2): adm_new_region, adm_set_bytes and adm_remove_region
 * write only inside the ADM, keep the other regions and their data where
 * they are, and leave an ADM that the SM accepts with the metadata of
 * adm_gen_type_info.  adm_reset leaves an empty ADM that the SM accepts.
 * The new region has a non-zero uid and a size that fits its type.
 * run_lib.py enumerates all backing-object sizes and all four operations.
 */
#include "adm.h"
#include <string.h>

#define A(c, msg) __CPROVER_assert((c), msg)
#define HDR       sizeof(AdmHeader)
#define RHDR      sizeof(AdmRegionHeader)

enum { OP_REMOVE, OP_NEW, OP_SET, OP_RESET };
_Static_assert(LIB_HEADER_BYTES == HDR, "the size sweep must start at sizeof(AdmHeader)");
_Static_assert(LIB_OP >= OP_REMOVE && LIB_OP <= OP_RESET, "unknown library operation");

#ifndef S_FIX
#define S_FIX 400
#endif

_Static_assert(LIB_BYTES >= HDR && LIB_BYTES <= S_FIX, "ADM size outside the configured range");

/* bound on the number of regions before the operation */
#ifndef N_MAX
#define N_MAX 2
#endif

char* __adm_malloc_start;
char* __adm_malloc_zone_stop;
bool __adm_malloc_initialized;

int sm_validate(uintptr_t adm, uintptr_t size, void* meta);

/* The SDK clears or copies a contiguous range of this ADM. Check the call
 * before modelling its effects. Each unwound store then has a constant
 * destination index, even when the SDK passes a symbolic region offset. */
static uint8_t* backing;

static bool writable_range(void* dst, size_t start, size_t n, size_t first) {
    return __CPROVER_same_object(dst, backing) && start >= first &&
           start <= LIB_BYTES && n <= LIB_BYTES - start && __CPROVER_w_ok(dst, n);
}

void* memset(void* dst, int c, size_t n) {
    const size_t first = LIB_OP == OP_RESET ? 0 : HDR;
    size_t start = (uintptr_t)dst - (uintptr_t)backing;
    bool fits = writable_range(dst, start, n, first);
    A(fits, "memset: destination range fits in the ADM");
    if (fits) {
        for (size_t i = first; i < LIB_BYTES; i++)
            if (i >= start && i - start < n)
                backing[i] = (uint8_t)c;
    }
    return dst;
}

void* memcpy(void* dst, const void* src, size_t n) {
    size_t start = (uintptr_t)dst - (uintptr_t)backing;
    bool fits = writable_range(dst, start, n, HDR);
    /* adm_set_bytes receives its source in a separate array. */
    bool readable = !__CPROVER_same_object(src, backing) && __CPROVER_r_ok(src, n);
    A(fits && readable, "memcpy: readable source and destination inside the ADM");
    if (fits && readable) {
        for (size_t i = HDR; i < LIB_BYTES; i++)
            if (i >= start && i - start < n)
                backing[i] = ((const uint8_t*)src)[i - start];
    }
    return dst;
}

/* the metadata the runtime passes when it shares the ADM */
static int still_valid(uint8_t* adm, uintptr_t S) {
    AdmTypeInfo ti[ADM_SLOT_MAX];
    size_t count;
    for (int i = 0; i < ADM_SLOT_MAX; i++)
        ti[i] = (AdmTypeInfo){ADM_UID_UNUSED, TYPE_NONE, 0, 0};
    adm_gen_type_info(ti, &count);
    return sm_validate((uintptr_t)adm, S, ti) == 0;
}

static int size_fits(AdmDataTypes t, size_t d) {
    switch (t) {
    case TYPE_BYTE: return d == 1;
    case TYPE_16: return d == 2;
    case TYPE_32: return d == 4;
    case TYPE_64: return d == 8;
    case TYPE_STATIC_ARR_16: return d % 2 == 0;
    case TYPE_STATIC_ARR_32: return d % 4 == 0;
    case TYPE_STATIC_ARR_64: return d % 8 == 0;
    case TYPE_STATIC_ARR_BYTE:
    case TYPE_ARR_BYTE:
    case TYPE_ARR_16:
    case TYPE_ARR_32:
    case TYPE_ARR_64:
    case TYPE_DYN_ALLOC_SPACE: return 1;
    default: return 0;
    }
}

void harness(void) {
    _Alignas(AdmHeader) uint8_t adm[LIB_BYTES];
    backing = adm;
    const uintptr_t S = sizeof(adm);
    AdmHeader* h = (AdmHeader*)adm;
    AdmTypeInfo meta[ADM_SLOT_MAX];
    __CPROVER_assume(h->data_n <= N_MAX);
    __CPROVER_assume(sm_validate((uintptr_t)adm, S, meta) == 0);
    adm_init_internals((uintptr_t)adm, S);

    /* Track an existing region, including an empty one. */
    size_t n0 = h->data_n, k, o, ksize = 0;
    uintptr_t kuid = ADM_UID_UNUSED, header_offset = 0, data_offset = 0;
    uint8_t kval   = 0;
    if (LIB_OP != OP_RESET && n0 > 0) {
        __CPROVER_assume(k < n0);
        header_offset = h->data_offsets[k];
        AdmRegionHeader* r = (AdmRegionHeader*)(adm + header_offset);
        kuid = h->uid_tbl[k];
        data_offset = r->offset;
        ksize = r->size;
        if (ksize > 0) {
            __CPROVER_assume(o < ksize);
            kval = adm[data_offset + o];
        }
    }

    uintptr_t uid, p = 0;
    size_t size;
    AdmDataTypes type;
    const bool remove = LIB_OP == OP_REMOVE;
    uint8_t src[S_FIX];
    ADMERR err     = ADM_ERR_SUCCESS;
    uintptr_t uid0 = n0 > 0 ? h->uid_tbl[0] : ADM_UID_UNUSED;
    if (LIB_OP == OP_SET) {
        size_t j;
        __CPROVER_assume(uid != ADM_UID_UNUSED && size <= S_FIX);
        err = adm_set_bytes(src, size, uid);
        if (size == 0)
            A(err == ADM_ERR_INVALID_ARGS, "set: zero size is rejected");
        if (err == ADM_ERR_SUCCESS) {
            uintptr_t q = 0;
            size_t qsize;
            A(adm_get_region(uid, &q, &qsize) == ADM_ERR_SUCCESS && qsize == size &&
                  q >= (uintptr_t)adm + HDR + RHDR && size <= S && q - (uintptr_t)adm <= S - size,
              "set: the region is inside the ADM and found by its uid");
            if (j < size)
                A(*(uint8_t*)(q + j) == src[j], "set: the region holds the bytes");
            A(h->data_n == n0 + 1, "set: one region more");
        } else {
            A(h->data_n == n0, "set: no region is added on failure");
        }
#ifdef REACH
        A(err != ADM_ERR_SUCCESS, "reach: bytes are set");
        A(size != 0 || err != ADM_ERR_INVALID_ARGS, "reach: a zero-size set is rejected");
#endif
    } else if (LIB_OP == OP_RESET) {
        size_t j;
        __CPROVER_assume(j < S);
        err  = adm_reset();
        A(err == ADM_ERR_SUCCESS && h->data_n == 0 && h->free_list == HDR,
          "reset: the ADM is empty");
        A(j >= HDR ? adm[j] == 0 : 1, "reset: the data is cleared");
#ifdef REACH
        A(n0 == 0, "reach: an ADM with a region is reset");
#endif
    } else if (remove) {
        err = adm_remove_region(uid);
        A(h->data_n == (err == ADM_ERR_SUCCESS ? n0 - 1 : n0), "remove: one region less");
#ifdef REACH
        /* witnesses, expected to fail */
        A(err != ADM_ERR_SUCCESS, "reach: a region is removed");
        A(!(err == ADM_ERR_SUCCESS && n0 >= 2 && uid == uid0),
          "reach: a region before another one is removed");
#endif
    } else {
        __CPROVER_assume(uid != ADM_UID_UNUSED && size_fits(type, size));
        p = (uintptr_t)adm_new_region(size, uid, type);
        if (p) {
            uintptr_t q = 0;
            size_t qsize;
            A(p >= (uintptr_t)adm + HDR + RHDR && size <= S && p - (uintptr_t)adm <= S - size,
              "new: the region is inside the ADM");
            A(adm_get_region(uid, &q, &qsize) == ADM_ERR_SUCCESS && qsize == size &&
                  (size == 0 || q == p),
              "new: the region is found by its uid");
            A(h->data_n == n0 + 1, "new: one region more");
        } else {
            A(h->data_n == n0, "new: no region is added on failure");
        }
#ifdef REACH
        A(!p, "reach: a region is added");
#endif
    }

    A(still_valid(adm, S), "the SM accepts the ADM after the operation");
#ifdef REACH_SHORT
    A(S == S_FIX, "reach: an operation completes on a shorter ADM");
#endif

    if (LIB_OP != OP_RESET && kuid != ADM_UID_UNUSED &&
        !(remove && err == ADM_ERR_SUCCESS && uid == kuid)) {
        uintptr_t q = 0;
        size_t qsize;
        A(adm_get_region(kuid, &q, &qsize) == ADM_ERR_SUCCESS && qsize == ksize,
          "the other regions are found by uid with the same size");
        bool same_offsets = false;
        for (size_t i = 0; i < h->data_n; i++) {
            if (h->uid_tbl[i] == kuid) {
                AdmRegionHeader* r = adm_get_region_header(i);
                same_offsets = h->data_offsets[i] == header_offset && r && r->offset == data_offset;
                break;
            }
        }
        A(same_offsets, "the other regions keep their header and data offsets");
        if (ksize > 0) {
            A(q == (uintptr_t)adm + data_offset, "the other regions keep their data pointer");
            A(*(uint8_t*)(q + o) == kval, "the data of the other regions is kept");
        }
#ifdef REACH
        if (LIB_OP == OP_NEW)
            A(ksize != 0, "reach: a zero-length region is kept");
#endif
    }
}
