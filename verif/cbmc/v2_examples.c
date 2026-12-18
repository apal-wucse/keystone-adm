/* Concrete acceptance and rejection cases corresponding to the TLA+ metadata checks. */
#include "harness.h"
#include <stddef.h>

typedef struct {
    AdmRegionHeader hdr;
    uint64_t data;
} Region;

typedef struct {
    AdmHeader hdr;
    Region regions[2];
} TwoRegions;

void harness(void) {
    AdmHeader empty = {0};
    AdmTypeInfo meta[ADM_SLOT_MAX] = {0};
    __CPROVER_assert(validate_adm_regions((uintptr_t)&empty, sizeof(empty), meta) != ADM_VALID,
                     "V2: an all-zero header is rejected");
    empty.free_list = sizeof(empty);
    __CPROVER_assert(validate_adm_regions((uintptr_t)&empty, sizeof(empty), meta) == ADM_VALID,
                     "V2: an empty ADM with empty metadata is accepted");

    TwoRegions adm = {0};
    adm.hdr.data_n = 2;
    adm.hdr.free_list = sizeof(adm);
    for (size_t i = 0; i < 2; i++) {
        uintptr_t header = offsetof(TwoRegions, regions) + i * sizeof(Region);
        uintptr_t data = header + offsetof(Region, data);
        adm.hdr.uid_tbl[i] = i + 1;
        adm.hdr.data_offsets[i] = header;
        adm.regions[i].hdr = (AdmRegionHeader){.type = TYPE_64, .offset = data, .size = 8};
        meta[i] = (AdmTypeInfo){.uid = i + 1, .type = TYPE_64, .size = 8, .offset = data};
    }
    __CPROVER_assert(validate_adm_regions((uintptr_t)&adm, sizeof(adm), meta) == ADM_VALID,
                     "V2: two regions with matching metadata are accepted");
    meta[1].offset = meta[0].offset;
    __CPROVER_assert(validate_adm_regions((uintptr_t)&adm, sizeof(adm), meta) != ADM_VALID,
                     "V2: a mismatch in the second metadata offset is rejected");
}
