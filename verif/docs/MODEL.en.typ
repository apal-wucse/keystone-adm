#import "model.typ": doc
#import "rocq.typ": rocq-appendix

#show: doc.with(title: [Formal Model of ADM / Protected Sharing], lang: "en")

This document formalizes, as a state transition system, the design in Chapter 3 of the dissertation, "Efficient Large-Scale Data Transfer Approach over the Trust Boundary". It does not depend on any particular verification tool. Machine-readable specifications (TLA+ and others) are to be written separately, with this document as the source of truth.

- Sections 1–7 describe the *design model as stated in the dissertation*.
- Section 8 lists the places where the implementation (`sm/src/`) departs from this model. These are candidates found by reading the code; the effect of seven of them was checked with the implementation model of Section 10.3. \#17 and \#18 were found by comparing the transitions of the implementation model with the code. None has been confirmed on hardware.

Japanese version: `MODEL.typ` (PDF: `MODEL.pdf`). The content is the same; section numbers and IDs are shared.

Notation: `x'` is the value after a transition, `∀h` ranges over all harts, `⊥` means undefined, and `[a, b)` is a half-open interval.

= 1. Scope and Assumptions

== 1.1 In scope

- Protection and validation of the ADM by the Security Monitor (SM).
- The configuration is fixed to `DEFAULT_NOPERM` (the ADM is inaccessible to the host by default).
- Enclaves are single-threaded (`MAX_ENCL_THREADS = 1`).

== 1.2 Out of scope

- The `DEFAULT_READ` mode.
- The internals of the runtime (RT) and the eapp. Both are abstracted as "a principal that may call stop with any sharing state and any metadata". As an exception, adding and removing regions with the enclave-side ADM library is checked for consistency with the validation function (Section 10.4).
- The allocator inside the ADM (`adm_alloc.c`). It is a simple malloc taken from elsewhere, and the validation of the SM does not look at the contents of the allocator's region (block sizes and the free list). The region is treated as such, and the behaviour of the allocator is not guaranteed. Giving that guarantee is a possible extension.
- Denial of service, physical attacks, and side channels (dissertation Section 3.3).
- Attestation, and the protection of private memory (EPM) itself (assumed as properties of the original Keystone).

== 1.3 Adversary (dissertation Section 3.3)
The adversary can:

- control every hart in the host context and read or write any memory that PMP allows;
- issue host SBI calls (create / run / resume / destroy) in any order, with any arguments, from any hart;
- launch malicious enclaves, which issue enclave SBI calls (stop variants / exit) with arbitrary arguments.

== 1.4 Assumptions (taken as given outside the model)
#table(
  columns: (2fr, 12fr),
  table.header([*ID*], [*Assumption*]),
  [H1], [PMP behaves as defined in the RISC-V Privileged Architecture. An S/U-mode access follows the permissions of the lowest-numbered matching entry],
  [H2], [The SM's code and data cannot be read or written from S/U mode (highest-priority PMP entry)],
  [H3], [PMP updates to all harts (via IPI) are synchronous. An update request does not return until every target hart has applied it],
  [H4], [Every hart is an IPI target. A hart that is stopped and started later obtains the correct PMP configuration when it starts],
  [H5], [The SM's own (M-mode) accesses to the ADM are not blocked by PMP],
  [H6], [There is no memory access path that bypasses PMP (such as DMA)],
  [H7], [The enclave issuing an enclave SBI call is identified correctly from the per-hart context information kept by the SM],
  [H8], [The SM reads or writes an address given by the caller of an SBI call only through the PMP check with the privilege of the caller, inside the EPM of the calling enclave, or inside a range the SM has registered as a PMP region (zeroing the UTM and the regions being destroyed, hashing the EPM, validating the ADM)],
)

H3 and H4 are the counterpart of premise K6 (Section 7.1): they are assumptions in the design model and proof obligations when verifying the implementation. H8 did not hold in `get_sealing_key`, which has been fixed (Section 8 \#15). For the fixed code it is checked with CBMC (Section 10.4).

= 2. Constants and Sets

#table(
  columns: (2fr, 12fr),
  table.header([*Name*], [*Definition*]),
  [`Harts`], [A finite set of harts (at least two)],
  [`EIDs`], [A finite set of enclave IDs],
  [`Perm`], [`{NONE, R, RW}`, ordered `NONE < R < RW`. The execute permission X is not in the range (X1)],
  [`Share`], [`{NONE, RONLY, RW}`],
  [`hostPerm(s)`], [`NONE → NONE`, `RONLY → R`, `RW → RW`],
  [`State`], [`{INVALID, FRESH, RUNNING, STOPPED, DESTROYING}`],
  [`Phase`], [`{IDLE, REVOKING, VALIDATING}`. Progress of run / resume inside the SM],
  [`SLOT_MAX`], [16. Maximum number of data regions],
  [`UID`], [A non-zero integer. 0 means "unused"],
  [`Type`], [`{BYTE, I16, I32, I64, ARR_*, STATIC_ARR_*, DYN_ALLOC}` (`*` is the element width 1/2/4/8)],
  [`Meta`], [A partial function from `UID` to `(type, size, offset)`, with a domain of at most `SLOT_MAX` elements],
  [`Region`], [A half-open interval of physical addresses `[base, base + size)`],
)

= 3. State Variables

== 3.1 State held by the SM (inaccessible to the host)
#table(
  columns: (5fr, 4fr, 11fr),
  table.header([*Variable*], [*Type*], [*Meaning*]),
  [`state[e]`], [`State`], [Lifecycle state of the enclave],
  [`share[e]`], [`Share`], [Sharing state: the permission granted (or to be granted) to the host],
  [`meta[e]`], [`Meta`], [Expected metadata used by the next validation],
  [`phase[e]`], [`Phase`], [Internal progress of run / resume],
  [`runner[e]`], [`Harts ∪ {⊥}`], [The hart executing e, or processing run / resume for e],
  [`ctx[h]`], [`HOST`, `ENC(e)`, `SM(e)`], [Context of hart h. `SM(e)` means it is processing an SBI call for e],
  [`epm[e]`, `utm[e]`, `adm[e]`], [`Region ∪ {⊥}`], [Placement of each region],
)

== 3.2 Hardware state
#table(
  columns: (2fr, 5fr, 7fr),
  table.header([*Variable*], [*Type*], [*Meaning*]),
  [`pmp[h][e]`], [`Perm`], [S/U-mode permission on e's ADM at hart h],
  [`mem[e]`], [ADM contents (byte sequence)], [Contents of e's ADM],
)

== 3.3 Ghost variables (auxiliary, for stating properties; absent from the implementation)
#table(
  columns: (2fr, 12fr),
  table.header([*Variable*], [*Meaning*]),
  [`sentMeta[e]`], [The metadata most recently supplied by a legitimate source: the argument of create, or the argument of the owner enclave's stop(RW)],
  [`snap[e]`], [`mem[e]` at the most recent stop],
  [`lastShare[e]`], [The kind of the most recent stop: the sharing state for a stop with a share, and otherwise an involuntary stop, an exit, or none (right after creation)],
)

= 4. Initial State

```
∀e: state[e] = INVALID, share[e] = NONE, meta[e] = ∅, phase[e] = IDLE,
    runner[e] = ⊥, epm[e] = utm[e] = adm[e] = ⊥
∀h: ctx[h] = HOST
∀h, e: pmp[h][e] = NONE
```

= 5. Transitions

Each transition means "when the guard holds, the effect happens atomically". Variables not mentioned are unchanged.

== 5.1 SM operations

=== Create(h, e, R_epm, R_utm, R_adm, m0) — issued by the host
#table(
  columns: (1fr, 6fr),
  [Guard], [`ctx[h] = HOST`, `state[e] = INVALID`, `NoOverlap(R_epm, R_adm)` (K1 in Section 7.1), a PMP entry is available, `|dom(m0)| ≤ SLOT_MAX`],
  [Effect], [`epm[e]' = R_epm`, `utm[e]' = R_utm`, `adm[e]' = R_adm`, `∀h': pmp[h'][e]' = NONE`, `share[e]' = RW`, `meta[e]' = m0`, `state[e]' = FRESH`, `sentMeta[e]' = m0`, `lastShare[e]' = ⊥`],
)

- `share = RW` expresses "the host has initialized the ADM, so validation is required before the first run".
- `m0` is supplied by the host (the adversary). The initial validation guarantees only that the ADM is consistent with `m0`. Whether the initial state (`m0` and the initial contents) is correct is a matter of judging, through attestation, whether the enclave was launched correctly, and is outside this model (dissertation Section 3.6.4).
- If the guard does not hold, nothing changes (K4).

=== RunBegin(h, e) — issued by the host
#table(
  columns: (1fr, 6fr),
  [Guard], [`ctx[h] = HOST`, `state[e] = FRESH`],
  [Effect], [`state[e]' = RUNNING`, `ctx[h]' = SM(e)`, `runner[e]' = h`, `phase[e]' = VALIDATING`],
)

Since every hart already has permission NONE after create, the transition proceeds to validation without a revocation phase.

=== ResumeBegin(h, e) — issued by the host
#table(
  columns: (1fr, 6fr),
  [Guard], [`ctx[h] = HOST`, `state[e] = STOPPED`, `phase[e] = IDLE`],
  [Effect], [`state[e]' = RUNNING`, `ctx[h]' = SM(e)`, `runner[e]' = h`, `phase[e]' = REVOKING`],
)

=== RevokeStep(h', e) — SM internal (application on each hart via IPI)
#table(
  columns: (1fr, 6fr),
  [Guard], [`phase[e] = REVOKING`, `pmp[h'][e] ≠ NONE`],
  [Effect], [`pmp[h'][e]' = NONE`],
)

=== RevokeDone(e) — SM internal
#table(
  columns: (1fr, 6fr),
  [Guard], [`phase[e] = REVOKING`, `∀h': pmp[h'][e] = NONE`],
  [Effect], [`phase[e]' = VALIDATING`],
)

Revocation is split into per-hart steps so that the properties can state that neither validation nor enclave resumption begins in an intermediate state of IPI synchronization (where only some harts still hold the permission).

=== ValidatePass(e) — SM internal
#table(
  columns: (1fr, 6fr),
  [Guard], [`phase[e] = VALIDATING`, and either `share[e] ≠ RW` or `WF(mem[e], |adm[e]|, meta[e])` (Section 6)],
  [Effect], [`share[e]' = NONE`, `meta[e]' = ∅`, followed by Enter],
)

*Enter* (part of the effect of ValidatePass): with `h = runner[e]`, `pmp[h][e]' = RW`, `ctx[h]' = ENC(e)`, `phase[e]' = IDLE`.

=== ValidateFail(e) — SM internal
#table(
  columns: (1fr, 6fr),
  [Guard], [`phase[e] = VALIDATING`, `share[e] = RW`, `¬WF(mem[e], |adm[e]|, meta[e])`],
  [Effect], [`ctx[runner[e]]' = HOST`, `runner[e]' = ⊥`, `phase[e]' = IDLE`, followed by DestroyBody(e)],
)

This corresponds to "the SM immediately destroys the enclave" in dissertation Section 3.6.4.

=== StopShare(h, e, s, m) — issued by the owner enclave (edge call)
#table(
  columns: (1fr, 6fr),
  [Guard], [`ctx[h] = ENC(e)`, `state[e] = RUNNING`, `s ∈ Share`, `s = RW ⇒ m ≠ ⊥ ∧ |dom(m)| ≤ SLOT_MAX`],
  [Effect (common)], [`state[e]' = STOPPED`, `share[e]' = s`, `ctx[h]' = HOST`, `runner[e]' = ⊥`, `snap[e]' = mem[e]`, `lastShare[e]' = s`],
  [Effect (`s = NONE`)], [`pmp[h][e]' = NONE`, `meta[e]' = ∅`],
  [Effect (`s = RONLY`)], [`∀h': pmp[h'][e]' = R`, `meta[e]' = ∅`],
  [Effect (`s = RW`)], [`∀h': pmp[h'][e]' = RW`, `meta[e]' = m`, `sentMeta[e]' = m`],
)

- A call whose guard does not hold (`s` out of range, or `RW` without metadata) is rejected and changes no state.
- Granting is modeled as atomic. In the intermediate states of granting, the calling hart is inside the SM and the enclave is not executing, so splitting it into steps does not affect the properties.
- Granting targets every hart, including harts executing other enclaves, because sharing is disclosure to the untrusted side (X2 is a property of the non-shared state only).

=== StopInvoluntary(h, e) — a stop without a sharing request, such as a timer interrupt
#table(
  columns: (1fr, 6fr),
  [Guard], [`ctx[h] = ENC(e)`, `state[e] = RUNNING`],
  [Effect], [Same as StopShare(h, e, NONE, ⊥)],
)

=== Exit(h, e) — issued by the owner enclave
#table(
  columns: (1fr, 6fr),
  [Guard], [`ctx[h] = ENC(e)`, `state[e] = RUNNING`],
  [Effect], [Same as StopShare(h, e, NONE, ⊥)],
)

=== Destroy(h, e) — issued by the host
#table(
  columns: (1fr, 6fr),
  [Guard], [`ctx[h] = HOST`, `state[e] ∈ {FRESH, STOPPED}`, `phase[e] = IDLE`],
  [Effect], [`state[e]' = DESTROYING`, followed by DestroyBody(e)],
)

*DestroyBody(e)* (executed in this order):

+ `mem[e]' = 0` (zero the ADM and the EPM)
+ Free the entries `pmp[h'][e]` for all `h'`. `adm[e]' = epm[e]' = utm[e]' = ⊥` (the physical region belongs to the host from here on)
+ `share[e]' = NONE`, `meta[e]' = ∅`, `state[e]' = INVALID`

== 5.2 Owner enclave operations
#table(
  columns: (3fr, 7fr, 4fr),
  table.header([*Transition*], [*Guard*], [*Effect*]),
  [EncRead(h, e)], [`ctx[h] = ENC(e)`, `pmp[h][e] ∈ {R, RW}`], [The enclave reads `mem[e]`],
  [EncWrite(h, e, v)], [`ctx[h] = ENC(e)`, `pmp[h][e] = RW`], [`mem[e]' = v`],
)

== 5.3 Adversary operations
Hart h is considered adversarial with respect to e when `ctx[h] = HOST`, or `ctx[h] = ENC(e2)` with `e2 ≠ e`.

#table(
  columns: (3fr, 8fr, 12fr),
  table.header([*Transition*], [*Guard*], [*Effect*]),
  [AdvRead(h, e)], [h is adversarial w.r.t. e, `pmp[h][e] ∈ {R, RW}`], [The adversary reads `mem[e]`],
  [AdvWrite(h, e, v)], [h is adversarial w.r.t. e, `pmp[h][e] = RW`], [`mem[e]' = v` (any value)],
  [Host SBI], [`ctx[h] = HOST`], [Attempt Create / RunBegin / ResumeBegin / Destroy of Section 5.1 with any arguments],
  [Malicious enclave], [`ctx[h] = ENC(e2)`], [Attempt StopShare / Exit for e2 with any arguments],
)

= 6. Specification of the Validation Function

The dissertation treats the validation function as an example that can be extended for each use. WF in this section specifies the structural check of the current implementation. It does not include checks based on the meaning of the data, which the dissertation leaves as future work. For this reason the checks of the validation function (V1, V2) stay bounded, and a proof that does not depend on the bound is not a goal.

The guarantees of the SM do not depend on what the validation function checks. The SM guarantees that validation always runs, that the host cannot interfere with it, and that the contents on resumption are the contents that were validated (L3, L8, L9, E2). The contents after a writable share could have been written by the host, and their values are not trusted even when validation passes. What accepted contents satisfy depends on the validation function and is not part of the guarantees of the SM.

== 6.1 ADM data structure (dissertation Section 3.6.3)
Positions are offsets from the base of the ADM. Let `S` be the size of the ADM.

```
ADM header (offset 0, size HDR)
  n            : number of active data regions
  free         : offset where the next region header goes (free_list)
  hoff[0..15]  : offset to each region header
  uid[0..15]   : UID of each region

Region header (offset hoff[i], size RHDR)
  type         : type of the region
  doff         : offset to the data body
  dsize        : size of the data body (bytes)
```

For region i, write `H_i = [hoff[i], hoff[i] + RHDR)` (header) and `D_i = [doff_i, doff_i + dsize_i)` (data body). All arithmetic is over mathematical integers (no wrap-around on overflow).

== 6.2 Structural predicate WF(mem, S, meta)
All of the following hold.

#table(
  columns: (2fr, 12fr),
  table.header([*ID*], [*Condition*]),
  [W1], [`n ≤ SLOT_MAX`],
  [W2], [`uid[0..n-1]` are pairwise distinct, all non-zero, and equal as a set to `dom(meta)` (the number and identity of regions match)],
  [W3], [`∀i < n`: `HDR ≤ hoff[i]` and `hoff[i] + RHDR ≤ S`],
  [W4], [`∀i < n`: `doff_i + dsize_i ≤ S`],
  [W5], [`hoff[0] < hoff[1] < … < hoff[n-1]`],
  [W6], [The ADM header `[0, HDR)`, every `H_i`, and every `D_i` are pairwise disjoint],
  [W7], [`∀i < n`: `type_i = meta[uid[i]].type`],
  [W8], [`∀i < n`: `doff_i = meta[uid[i]].offset`],
  [W9], [`∀i < n`: `SizeOK(type_i, dsize_i, meta[uid[i]].size)`],
  [W10], [`∀i < n`: `doff_i = hoff[i] + RHDR` (the data body follows its region header)],
  [W11], [`HDR ≤ free`, and `∀i < n`: `doff_i + dsize_i ≤ free`],
  [W12], [`free` and every `hoff[i]` (`i < n`) are multiples of 8],
)

`SizeOK(t, d, s)`:
#table(
  columns: (5fr, 8fr),
  table.header([*Type*], [*Condition*]),
  [BYTE / I16 / I32 / I64], [`d = 1 / 2 / 4 / 8`],
  [STATIC_ARR_w (w = 1, 2, 4, 8)], [`d = s × w`],
  [ARR_w (variable-length array)], [No constraint (only the range checks W4 and W6)],
  [DYN_ALLOC], [`d = s`],
)

A variable-length array is the type an enclave selects when it does not care about the size of the data; not comparing `dsize` with an expected value is intended by design. For this type, only the number, type, offset, and range (W4, W6) are validated.

By W5, W6 and W10, the regions are in the order of their index (`doff_i + dsize_i ≤ hoff[i+1]`). By W8 and W10, `meta` also fixes the position of the region headers. W10–W12 are the layout that the enclave-side library relies on when it adds and removes regions (Section 8 \#16). There is no upper bound on `free`: when the ADM is almost full, the library sets `free` above S.

== 6.3 Requirements on the validation function

- *Safety (V1)*: for any `mem`, any `meta`, and any `S > 0`, the validation function reads nothing outside `[0, S)`, writes nothing, causes no integer overflow, and terminates. The SM needs this to read untrusted contents in M mode, so it is required of any validation function.
- *Agreement with the specification (V2)*: if the sample validation function returns success, then `WF(mem, S, meta)` holds. This confirms that the sample decides as its own specification says; the guarantees of the SM do not rest on it.

= 7. Properties

This section divides what is stated about the model into four classes. The goals of the proof are confidentiality (E1) and integrity (E2); everything else is either a premise or a fact shown on the way to them.

#table(
  columns: (3fr, 9fr, 6fr, 3fr),
  table.header([*Class*], [*Meaning*], [*In the proof*], [*IDs*]),
  [Assumptions (Section 7.1)], [What holds outside the model: the hardware, and what Keystone has to satisfy regardless of the ADM], [Not proved; used as premises], [H1–H8, K1–K6],
  [Design requirements (Section 7.2)], [The decisions on how each operation of the SM behaves; the transition rules of Section 5 define them], [Not proved; they are the definition of the model], [R1–R9],
  [Intermediate properties (Section 7.3)], [Facts that have to be shown for every reachable state in order to derive E1 and E2], [Proved from the assumptions and the design requirements], [L1–L10],
  [Final properties (Section 7.4)], [Confidentiality and integrity], [Proved from the intermediate properties], [E1, E2],
)

A design requirement is a decision about one operation. The intermediate and final properties are claims about the whole: they hold whatever the order of the operations and whichever harts issue them, including concurrent calls from several harts. The properties therefore do not follow from stating the design requirements alone; they need a proof.

Section 7.5 lists properties that follow from the design requirements but are not used to derive E1 and E2 (X1–X4), and Section 7.6 the properties of the validation function (V1, V2). The IDs are numbered in the order of the proof. Section 7.7 gives the corresponding TLA+ property names and Rocq theorem names.

== 7.1 Assumptions

The assumptions on the environment are H1–H8 of Section 1.4. In addition, the following are premises on Keystone itself. Keystone has to satisfy each of them regardless of the ADM, and the proof of the safety of the ADM uses them as premises.

#table(
  columns: (2fr, 4fr, 12fr),
  table.header([*ID*], [*Premise*], [*Statement*]),
  [K1], [Protected regions do not overlap], [`NoOverlap`: `adm[e]` is disjoint from the SM region, `epm[e]`, `utm[e]`, and `epm[e2]` and `adm[e2]` for every `e2 ≠ e`],
  [K2], [Priority order of entries], [SM entry < EPM and ADM entries of each enclave < UTM / host OS entries (a smaller number means a higher priority)],
  [K3], [The effective protected range is as specified], [The set of addresses that an entry matches is exactly its region. Rewriting the address register used as a TOR lower bound does not change the matching range of any other entry],
  [K4], [No intermediate state is left on failure], [When Create fails, every variable equals its value before the call],
  [K5], [Restriction on the issuer of SBI calls], [StopShare / StopInvoluntary / Exit are issued only from a hart with `ctx[h] = ENC(e)`, and only on the enclave itself. Create / RunBegin / ResumeBegin / Destroy are issued only from `ctx[h] = HOST` (a consequence of H7)],
  [K6], [Completion of IPI synchronization], [A PMP update for all harts is applied on every hart when the request returns, including harts that start later (H3, H4)],
)

By K1–K3, the abstract permission `pmp[h][e]` of Section 5 agrees with the effective permission on physical addresses.

- *Isolation of private memory*: for each page of the private memory of e, on a hart that is not executing e, the only matching entry is the EPM entry of e (no permission). Sharing an ADM never exposes the private memory of another enclave.
- *Faithfulness of ADM permissions*: for each page of the ADM of e, the permission of every matching entry is exactly `pmp[h][e]`. This lifts the properties of Sections 7.3 and 7.4 from the abstract `pmp[h][e]` to physical addresses.

K1 is needed because an ADM entry can have a higher priority than the private-memory entry of another enclave. If overlap were allowed, a malicious enclave could expose the private memory of another enclave by sharing its own ADM.

Whether these premises actually hold is checked separately in Section 10 (K1, K2 and the two consequences above with TLA+ and Rocq; the implementation of K1–K4 with CBMC; K6 with the implementation model). Those results are not part of the proof of the safety of the ADM; they support its premises.

The following does not concern safety; it is out of scope and has no ID.

- *Flexibility of region allocation* (no dependence on the NAPOT condition): the guard of Create can be satisfied for any page-aligned `base` and any `size > 0` that is a multiple of the page size.

== 7.2 Design requirements

These are the decisions on each operation of the SM; the transition rules of Section 5 define them. "Origin" says whether a requirement is in the original Keystone or is added with the ADM.

#table(
  columns: (2fr, 4fr, 13fr, 3fr),
  table.header([*ID*], [*Operation*], [*Requirement*], [*Origin*]),
  [R1], [Creation (Create)], [The permission on the ADM is NONE on every hart. The sharing state is RW and the metadata is the argument of the creation, so that the first run validates the ADM], [ADM],
  [R2], [Request to run or resume (RunBegin, ResumeBegin)], [Only the host can issue it, on an enclave that is FRESH or STOPPED. The issuing hart is recorded as the runner and enters the SM. A run proceeds to validation and a resume to revocation], [Keystone, ADM],
  [R3], [Revocation (RevokeStep, RevokeDone)], [The permission on the ADM is set to NONE on every hart, and validation starts only when all of them are NONE], [ADM],
  [R4], [Validation and entry (ValidatePass)], [The enclave is entered only out of the validation phase. If the sharing state is RW, only when the contents pass validation against the metadata held by the SM. On entry the sharing state becomes NONE, the metadata is cleared, and RW is granted to the runner only. The contents are not changed], [ADM],
  [R5], [Failed validation (ValidateFail)], [The enclave is not entered and is destroyed], [ADM],
  [R6], [Stop (StopShare, StopInvoluntary, Exit)], [Only the running enclave itself can issue it. The sharing state and the metadata are replaced by the arguments. Without a share, the permission of the runner becomes NONE; with a share, every hart is granted `hostPerm(share)`. A writable share requires metadata. An involuntary stop and an exit are stops without a share], [Keystone, ADM],
  [R7], [Destruction (Destroy)], [Only the host can start it, on an enclave that is FRESH or STOPPED. The ADM is zeroed before it is released. The release clears the sharing state, the metadata and the permissions of all harts], [Keystone, ADM],
  [R8], [Changes of the sharing state], [Only the operations of R1, R4, R6 and R7 change the sharing state and the metadata], [ADM],
  [R9], [Kinds of permission], [A permission granted on the ADM is NONE, R or RW; it never includes execution], [ADM],
)

== 7.3 Intermediate properties

These are the facts that the proofs of E1 and E2 use. They are shown for every reachable state from the assumptions and the design requirements. They are numbered in the order of dependency: the proof of a property uses only properties before it. "Used by" names the final properties that need the fact, directly or through the proof of another intermediate property.

#table(
  columns: (2fr, 5fr, 11fr, 2fr),
  table.header([*ID*], [*Claim*], [*Formal statement*], [*Used by*]),
  [L1], [A hart that runs or enters an enclave is the runner of that enclave], [`ctx[h] ∈ {ENC(e), SM(e)} ⇒ runner[e] = h ∧ state[e] = RUNNING`. If `ctx[h] = ENC(e)`, then `phase[e] = IDLE`], [E1, E2],
  [L2], [Right after creation, no hart can access the ADM], [`state[e] = FRESH ⇒ ∀h: pmp[h][e] = NONE`], [E1, E2],
  [L3], [During validation no hart can access the ADM (only the SM does)], [`phase[e] = VALIDATING ⇒ ∀h: pmp[h][e] = NONE`], [E1, E2],
  [L4], [While the enclave runs, only the running hart can access the ADM], [`ctx[h] = ENC(e) ⇒ pmp[h][e] = RW ∧ ∀h2 ≠ h: pmp[h2][e] = NONE`], [E1, E2],
  [L5], [The permission of a non-owner never exceeds the sharing state the enclave stated], [`ctx[h] ≠ ENC(e) ∧ adm[e] ≠ ⊥ ⇒ pmp[h][e] ≤ hostPerm(share[e])`], [E1, E2],
  [L6], [A stop without a share gives the host no permission], [`state[e] = STOPPED ∧ lastShare[e] ∈ {involuntary, exit} ⇒ share[e] = NONE ∧ ∀h: pmp[h][e] = NONE`], [E1],
  [L7], [On destruction, the contents of the ADM are erased before the region returns to the host], [`phase[e] = ZEROED ∧ share[e] ≠ RW ⇒ mem[e] = 0`], [E1],
  [L8], [After creation and after a stop that grants write access, validation is pending until the enclave is entered], [If e is FRESH, STOPPED, or being run or resumed, and the most recent stop is not one without write access (this includes right after creation), then `share[e] = RW`], [E2],
  [L9], [Validation uses the metadata most recently supplied by a legitimate source], [`share[e] = RW ∧ state[e] ≠ INVALID ⇒ meta[e] = sentMeta[e]`], [E2],
  [L10], [Unless write access was granted, the contents are those at the stop], [If e is STOPPED or being resumed, and the most recent stop granted no write access, then `mem[e] = snap[e]`], [E2],
)

L3 expresses the order "revoke → validate → grant" as an invariant.

L7 says that no contents of the enclave remain when the region is released (a release exposes the region to the host). If the enclave is destroyed while RW-shared, the host can write between zeroing and release, so "`mem[e] = 0` at every release" does not hold (a counterexample was confirmed with TLC). What remains then is what the host itself wrote. The enclave does not run after the zeroing (L1).

L8 guarantees that validation is not skipped when the host could have written. When `share[e] = RW`, the SM lets the enclave in only with contents that pass validation (R4). Only legitimate operations change the sharing state (R8), so the host cannot turn RW into another value to skip validation.

== 7.4 Final properties

#table(
  columns: (2fr, 8fr, 13fr, 2fr),
  table.header([*ID*], [*Claim*], [*Formal statement*], [*Derived from*]),
  [E1 Confidentiality], [A hart other than the owner has a permission on the ADM only within what the enclave shared], [In every reachable state: (1) the permission of a non-owner does not exceed the sharing state (L5); (2) while the enclave runs, no hart other than the runner has a permission (L4); (3) after a stop without a share, the sharing state is NONE and no hart has a permission (L6); (4) after the zeroing of a destruction, the contents are zero unless the ADM is RW-shared (L7). In addition, the transition that enters the enclave happens only when no hart holds a permission (L3)], [L1–L7],
  [E2 Integrity], [The ADM contents the enclave reads are either what it left or what the SM validated], [The transition that enters the enclave does not change `mem[e]`, and at that moment one of the following holds. (a) The most recent stop granted no write access, and `mem[e] = snap[e]` (the contents at the stop). (b) In every other case (the first run, and after an RW share), `mem[e]` is the contents that the SM accepted when it applied the validation function with `sentMeta[e]`], [L1–L5, L8–L10],
)

E1 is about the permissions and uses no auxiliary variable about the contents. "When the ADM is not shared, no hart other than the running one has a permission" follows from (1) and (2).

The point of E2 is that (a) and (b) are exhaustive. That the enclave is never entered without validation after write access was granted is by L8.

E2 does not claim that validated contents are correct. The contents after an RW share could have been written by the host, and what accepted contents satisfy depends on the validation function. The sample validation function checks only the structure (number, types, sizes, offsets), not the correctness of the values in the data bodies (V2; dissertation Section 3.8.2). What happens to an enclave that failed validation (X3) is not part of E2.

== 7.5 Other properties that follow from the design requirements

The following properties are not used to derive E1 and E2. They are not proved for the design model; the implementation model (Section 10.3) checks them, to confirm that the implementation keeps the design requirements.

#table(
  columns: (2fr, 5fr, 11fr, 3fr),
  table.header([*ID*], [*Claim*], [*Formal statement*], [*Relation*]),
  [X1], [The ADM never gets execute permission], [The ADM PMP entry of every hart always has X = 0. In the model, the range of the permissions has no X], [R9],
  [X2], [When the ADM is not shared, no other enclave can access it], [`share[e] = NONE ∧ pmp[h][e] ≠ NONE ⇒ ctx[h] = ENC(e)`], [A consequence of L5],
  [X3], [After validation failure the enclave is being destroyed or has been released, and cannot execute], [For an e that failed validation, `state[e] ∈ {DESTROYING, INVALID} ∧ ∀h: ctx[h] ≠ ENC(e)` (until Create reuses the ID). The weaker form states the second part only], [R5],
  [X4], [At most one hart destroys a given enclave], [At most one hart is in the middle of destroying e], [R7],
)

== 7.6 The validation function

#table(
  columns: (2fr, 5fr, 12fr, 3fr),
  table.header([*ID*], [*Claim*], [*Role*], [*Dissertation*]),
  [V1], [The validation function is safe], [The safety of the SM itself, required of any validation function (Section 6.3). The model presupposes that validation does not change the contents and has no effect outside the SM], [3.8.3],
  [V2], [The sample validation function decides as its specification WF says], [A check of the sample (Section 6.3). The proofs of Sections 7.3 and 7.4 do not use what WF says], [3.6.4],
)

== 7.7 Names in TLA+ and Rocq

The first table maps document IDs and earlier IDs to the TLA+ properties or implementation checks. The second maps document IDs to the corresponding Rocq theorems.

#table(
  columns: (2fr, 3fr, 12fr),
  table.header([*ID*], [*Earlier ID*], [*TLA+ names and implementation checks*]),
  [K1], [C1], [`K1_RegionsDisjoint` (`ADMRegions`)],
  [K2], [C2], [`K2_SMNotShadowed` (`ADMRegions`)],
  [K3], [C3], [— (`pmp_regions.c` with CBMC)],
  [K4], [C5], [— (`pmp_regions.c` and `TABLE` of `h8.c` with CBMC)],
  [K5], [D1], [— (placed as guards of the transitions)],
  [K6], [D4], [— (the implementation model checks without assuming it)],
  [L1], [D2(a), D2(d)], [`L1_RunnerConsistent`],
  [L2], [A1], [`L2_InitialProtection`],
  [L3], [B2, B8], [`L3_NoAccessDuringValidation`],
  [L4], [A2], [`L4_ExclusiveWhileRunning`],
  [L5], [A3], [`L5_OnlyExplicitGrant`],
  [L6], [A8], [`L6_NoGrantWithoutShare`],
  [L7], [A9], [`L7_ZeroedBeforeRelease`],
  [L8], [B1, B5], [`L8_PendingValidation`],
  [L9], [B4, D2(b)], [`L9_FreshMetadata`],
  [L10], [E2], [`L10_ContentsPreserved`],
  [E1], [E1, A4], [`E1_Confidentiality`, `E1_RevokedBeforeEnter`],
  [E2], [E2], [`E2_Integrity`],
  [X1], [A5], [— (by the range of the permissions)],
  [X2], [A6], [`X2_IsolatedWhenNotShared` (implementation model)],
  [X3], [B3], [`X3_FailClosed`, `X3_NeverRunsAgain` (implementation model)],
  [X4], [D3], [`X4_SingleDestroyer` (implementation model)],
  [V1], [B7], [— (`v1.c` with CBMC)],
  [V2], [B6], [— (`v2.c` with CBMC)],
  [—], [C4], [Flexibility of region allocation; no longer checked],
  [—], [D3], [That the properties hold in any order (beginning of Section 7)],
)

#table(
  columns: (2fr, 15fr),
  table.header([*ID*], [*Rocq*]),
  [K1], [`ADMRegions.reachable_regions_disjoint`],
  [K2], [`ADMRegions.reachable_sm_excludes_enclave_entries`],
  [L1], [`ADM.context_identifies_running_enclave_and_runner`],
  [L2], [`ADM.no_pmp_access_when_fresh`],
  [L3], [`ADM.no_pmp_access_during_validation`],
  [L4], [`ADM.exclusive_pmp_access_while_executing`],
  [L5], [`ADM.nonowner_permission_bounded_by_share`],
  [L6], [`ADM.no_access_after_interrupt_or_exit`],
  [L7], [`ADM.zeroed_contents_without_write_share`],
  [L8], [`ADM.write_share_pending_entry`],
  [L9], [`ADM.write_share_metadata_matches_source`],
  [L10], [`ADM.contents_match_stop_snapshot`],
  [E1], [`ADM.adm_confidentiality`],
  [E1], [`ADM.no_pmp_access_before_entry`],
  [E2], [`ADM.entry_contents_preserved_or_validated`],
)

The following properties of the earlier versions are gone. A6 and B3 remain in the implementation model as X2 and X3. A7 (what changes the sharing state) is the design requirement R8 itself. State consistency such as D2(c) is not used for E1 and E2 and was dropped. The earlier form of E1 (on the contents, with the auxiliary variable `secret`) and B1 (with the auxiliary variable `dirty`) are replaced by E1 on the permissions and by L8.

= 8. Differences between the Dissertation and the Implementation

These are candidates found by code reading. For \#1, \#5, \#6, \#7, \#11, \#12 and \#13, the effect on the properties of Section 7 was checked with the implementation model of Section 10.3. \#17 and \#18 were found by comparing the transitions of the implementation model with the code (Section 10.3). The others are outside the scope of the model or are handled at the code level. \#2–\#4 and \#16 are problems of the sample validation function and the enclave-side library; they do not break the guarantees of the mechanism of the SM (the properties of Sections 7.3–7.5).

\#1–\#7 and \#11–\#18 have been fixed (in `sm/src/`, except the library and the runtime of \#16). For \#17, the failure path also clears the entry of the enclave table before releasing the eid (`clear_enclave_metadata` in `enclave.c`, shared with destroy). For \#18, the trap handler for enclaves does not pass a call of the HSM extension to OpenSBI and returns `SBI_ERR_DENIED` (`sbi_trap_hack.c`). For \#16, W10–W12 are added to WF and checked by the SM (`adm.c`), and the library and the runtime are corrected (`sdk/src/edge/adm.c`, `runtime/call/syscall.c`). Removing a region no longer moves the other regions. For \#15, both buffers are checked to be inside the EPM of the calling enclave, and the identifier is limited to 1024 bytes (`enclave.c`). \#14 is fixed in `pmp.c` after the CBMC check of Section 10.4. \#2–\#4 are fixed in `adm.c` after the CBMC check of Section 10.4. \#1 and \#5 are fixed as `FixValidateFail` and `FixStaleMeta` of Section 10.3 (`enclave.c`). For \#6, \#11 and \#12, `stop_enclave_with_share` checks its arguments and the state first, and the guard of `destroy_enclave` is limited to FRESH / STOPPED. \#7 and \#13 are fixed as `FixHartRestart` (`init_resend`), `FixNonRetSuspend` and `FixStopping` of Section 10.3 (`pmp.c`, `ipi.c`, `sm.c`, `enclave.c`). The re-send of \#7 was corrected after its first version turned out to leave a race (Section 10.3). The "Implementation" column of the table describes the code before the fix.

#table(
  columns: (1fr, 3fr, 6fr, 8fr, 7fr),
  table.header([*\#*], [*Related properties*], [*Design model*], [*Implementation*], [*Location*]),
  [1], [X3], [The enclave is destroyed on validation failure], [Only an error is returned. The enclave stays at `state = RUNNING` with `n_thread = 1`. In this state neither resume (`n_thread < MAX_ENCL_THREADS` is false) nor destroy (`state <= STOPPED` is false) is accepted, so the enclave does not execute, but zeroing and PMP entry release do not happen either], [`enclave.c` `run_enclave`, `resume_enclave`],
  [2], [V2 (W2)], [The number of regions and the UID set match `meta`], [Only the `data_n` regions on the ADM side are traversed. Validation succeeds even if a region in `meta` is missing from the ADM. Duplicate UIDs are not checked], [`adm.c` `validate_adm_regions`],
  [3], [V2 (W7)], [The `type` in the region header is compared with `meta`], [The `type` field of the region header is never read. The size check uses the type from `meta`], [same],
  [4], [V2 (W3, W4, W6), V1], [Overflow-free range checks; headers and data bodies are disjoint], [`data->offset + data->size` has no overflow check. Layouts where a data body overlaps the ADM header or a region header are not excluded. The last region has no overlap check against a successor. CBMC also found region headers overlapping each other or the ADM header, and overflow of the `meta` size times the element width (Section 10.4)], [same],
  [5], [L9, E2], [`meta` is replaced on every stop and cleared unless `RW`], [Only the first `count` entries are overwritten; the rest keep their previous values. Metadata passed with `NONE` / `RONLY` is stored and is not cleared on resume], [`enclave.c` `stop_enclave_with_share`],
  [6], [R6], [Out-of-range `s` is rejected], [`share_type` is stored without a check (under `DEFAULT_NOPERM` it is later corrected to `NONE`). `share` is updated even when `state ≠ RUNNING`, before the failure is returned], [same, `context_switch_to_host`],
  [7], [K6 (H4)], [Every hart is a synchronization target], [The IPI targets the set of harts that are interruptible (STARTED or SUSPENDED) at that moment. In addition, a hart restarted with HSM hart_stop / hart_start goes through the OpenSBI warm boot, `sm_init(false)` and `pmp_init()`, and its PMP is initialized with the SM and OS regions only. The entries of existing enclaves are not programmed. A hart woken from non-retentive suspend goes through `init_warm_resume`, where `sbi_hart_pmp_configure` programs the root domain's "all memory" region with a higher priority than every SM entry; `final_init` is not called], [`ipi.c` `send_and_sync_pmp_ipi`, `sm.c` `sm_init`, OpenSBI 1.1 `sbi_hsm_hart_interruptible_mask`, `init_warm_startup`, `init_warm_resume`],
  [8], [6.1], [The ADM header holds the ADM size], [The SM-side `AdmHeader` has no size field and has `free_list` instead. The size is taken from the PMP region information], [`adm.h`],
  [9], [Scope], [Fixed to `DEFAULT_NOPERM`], [`DEFAULT_READ` can be selected through `create_args.adm_protection`. Implementation verification takes `DEFAULT_NOPERM` as a precondition], [`enclave.c` `create_enclave`],
  [10], [Flexibility of region allocation], [—], [The `base` and `size` of a region are restricted to page (4 KiB) granularity, coarser than the 4-byte granularity of TOR itself], [`pmp.c` `pmp_region_init`],
  [11], [X4, E1], [The guard of Destroy is `state ∈ {FRESH, STOPPED}`], [The guard is `state >= 0 ∧ state <= STOPPED`, which also admits `DESTROYING` (= 0) and `ALLOCATED`. A destroy for the same ID from another hart may be accepted while destruction is in progress (inherited from the original Keystone)], [`enclave.c` `destroy_enclave`, `ENCLAVE_EXISTS`],
  [12], [L1, L4, L7, E1], [Out-of-range arguments are rejected without changing the state], [The check for `type_info == NULL` with `share_type == RW` comes after `n_thread` has been decremented and `state` set to `STOPPED`. In that case an error is returned without switching to the host, so the enclave keeps running while the SM records `STOPPED` and `n_thread = 0` (found by code reading while building the implementation model)], [`enclave.c` `stop_enclave_with_share`],
  [13], [L2–L7, L10, E1, E2, X2], [A stop is atomic: when the enclave is STOPPED, the PMP switch is complete], [`stop_enclave_with_share`, `stop_enclave` and `exit_enclave` set `state = STOPPED` under the lock, drop the lock, and only then call `context_switch_to_host`. That function reads `share` as it is at that moment, calls `pmp_set_global` / `pmp_set_keystone`, and swaps the register context in `threads[0]`. Between dropping the lock and the end of the switch, a resume or destroy from another hart is accepted (found by checking the implementation model; switching outside the lock is inherited from the original Keystone)], [`enclave.c` `stop_enclave_with_share`, `stop_enclave`, `exit_enclave`, `context_switch_to_host`],
  [14], [K2, K3], [The entries of the ADM and the EPM lie between the SM and OS entries and are shared with no other region], [A UTM (`PMP_PRI_BOTTOM`) shares the lowest-priority register with the OS region. Freeing a UTM clears that bit of `reg_bitmap`, so once `PMP_PRI_ANY` allocations (EPM, ADM) have used up registers 1–6, the next one receives the lowest-priority register. The entry of that region is overwritten by the OS region (all memory, all permissions) on every switch to the host. The host only needs to create and destroy enclaves (found with CBMC; inherited from the original Keystone)], [`pmp.c` `get_free_reg_idx`, `get_conseq_free_reg_idx`, `pmp_region_free_atomic`],
  [15], [H8 (premise of E1, E2)], [The SM reads and writes only memory the caller can access], [`get_sealing_key` uses the two physical addresses passed by the enclave (where the key is written, where the identifier is read) in M-mode as they are, without a range check. The identifier length is unbounded as well, and is the size of a variable-length array on the SM stack. A malicious enclave can overwrite any physical address with the key and its signature (192 bytes). By having one byte read as the identifier and comparing the derived key with the keys of its own 256 candidates, it can also read any physical address (the EPM and ADM of other enclaves, the private key of the SM). Found by code reading; inherited from the original Keystone. The write outside the EPM was confirmed on QEMU with the UTM as the destination (Section 10.5); the read was not run], [`enclave.c` `get_sealing_key`, `sm.c` `sm_derive_sealing_key`],
  [16], [V2],[An ADM that passes validation is safe to use with the enclave-side library], [Validation (W1–W9) constrains neither the position of a region header relative to its data, nor the order of the regions, nor `free_list`. The library trusts all three. If the host rewrites them during a writable share, the ADM still passes validation, and adding or removing a region after the resume writes outside the ADM (the size computations of `adm_setup_new_hdr` and `adm_remove_region` wrap around). The runtime removes and adds a region for every delegated syscall. The library itself was also wrong: `adm_remove_region` does not update `offset` in the headers of the later regions when it removes a region other than the last, so that without any action by the host the data is misplaced and the next validation fails; `adm_reset` writes an address, not an offset, to `free_list` (found by code reading; the removal error was confirmed with a unit test and on QEMU). `adm_gen_type_info` and the runtime put the size in bytes, not the number of elements, into the metadata of a static-length array (found by the CBMC check)], [`sdk/src/edge/adm.c`, `runtime/call/syscall.c`, `sm/src/adm.c` `validate_adm_regions`],
  [17], [K4], [When Create fails, every variable is as before the call], [The failure path of `create_enclave` frees the PMP regions and releases the eid, but does not undo what it wrote to the enclave table: the region types and the ADM settings (`regions[]`, `adm_default_protection`, `type_info`). `regions[2]` and the ADM settings are written only for an enclave with an ADM. The next enclave without an ADM created on the same eid therefore finds the old values, and the SM treats a freed PMP region as the ADM of that enclave (found by comparing the implementation model with the code. The failure path of the original Keystone does not undo the table either, but every create rewrites the same `regions[0]` and `regions[1]`, so no old value is used)], [`enclave.c` `create_enclave`],
  [18], [Scope (a premise of the model of Section 10.3)], [The host stops, starts and suspends harts], [An ecall in enclave context goes to the dispatcher of OpenSBI also for extensions other than Keystone's. If an enclave stops its own hart with hart_stop of HSM, the per-hart context of the SM (`cpus[]`) stays that of the enclave, and the enclave stays RUNNING. Once the host restarts that hart, the SBI calls from that hart are treated as calls from that enclave. Only the enclave itself (its runtime) can make this call, and we expect the effect to stay within that enclave, but this has not been checked (found by comparing the implementation model with the code. It comes from the original Keystone)], [`sbi_trap_hack.c` `sbi_trap_handler_keystone_enclave`, `cpu.c`],
)

= 9. Correspondence between the Model and the Implementation

#table(
  columns: (11fr, 12fr, 6fr),
  table.header([*Model transition*], [*Implementation function*], [*File*]),
  [Create], [`create_enclave`, `is_create_args_valid` (on failure, `clear_enclave_metadata` undoes the table)], [`sm/src/enclave.c`],
  [RunBegin, ValidatePass / ValidateFail (first run)], [`run_enclave`], [`sm/src/enclave.c`],
  [ResumeBegin, RevokeStep, RevokeDone, ValidatePass / ValidateFail], [`resume_enclave` (revocation is `pmp_set_global(rid, PMP_NO_PERM)`)], [`sm/src/enclave.c`],
  [Enter], [`context_switch_to_enclave`], [`sm/src/enclave.c`],
  [StopShare], [`sbi_sm_stop_enclave_with_share` → `stop_enclave_with_share` → `context_switch_to_host`], [`sm/src/sm-sbi.c`, `sm/src/enclave.c`],
  [StopInvoluntary], [`sbi_sm_stop_enclave` → `stop_enclave`], [same],
  [Exit], [`sbi_sm_exit_enclave` → `exit_enclave`], [same],
  [Destroy, DestroyBody], [`destroy_enclave`], [`sm/src/enclave.c`],
  [Validation function (Section 6)], [`validate_adm_regions`], [`sm/src/adm.c`],
  [Metadata intake], [`copy_adm_type_info`], [`sm/src/adm_utils.h`],
  [Adding and removing regions and generating the metadata on the enclave side (WF is preserved; Section 10.4)], [`adm_new_region`, `adm_remove_region`, `adm_gen_type_info`], [`sdk/src/edge/adm.c`],
  [Single-hart update of `pmp[h][e]`], [`pmp_set_keystone`], [`sm/src/pmp.c`],
  [All-hart update of `pmp[h][e]`], [`pmp_set_global` → `send_and_sync_pmp_ipi`], [`sm/src/pmp.c`, `sm/src/ipi.c`],
  [Region overlap check (K1)], [`detect_region_overlap`, `pmp_region_init`], [`sm/src/pmp.c`],
  [TOR / NAPOT selection and placement (K2, K3, flexibility of region allocation)], [`pmp_region_init`, `tor_region_init`, `napot_region_init`], [`sm/src/pmp.c`],
  [Caller restriction (K5)], [`sbi_ecall_keystone_enclave_handler` (`cpu_is_enclave_context`)], [`sm/src/sm-sbi-opensbi.c`],
  [HSM operations on harts (implementation model; the host only)], [HSM of OpenSBI 1.1. `sbi_trap_handler_keystone_enclave` refuses calls in enclave context], [`sm/src/sbi_trap_hack.c`, `sm/src/sm.c`],
  [`state[e]`], [`enclaves[eid].state` (the implementation's `ALLOCATED` is an intermediate state between ID allocation and completion of create; it does not appear in the design model, where Create is atomic; the implementation model has it)], [`sm/src/enclave.h`],
  [`share[e]`, `meta[e]`], [`enclaves[eid].adm_state_info`], [`sm/src/enclave.h`, `sm/src/adm.h`],
)

= 10. Verification Status

== 10.1 Model checking of the design model with TLA+

The specifications are in `verif/tla/`. `make check` runs the checks and `make reach` confirms reachability. The guarantee extends only to the size of the checked configurations.

#table(
  columns: (3fr, 4fr, 9fr),
  table.header([*Property*], [*Specification / configuration*], [*Result and treatment*]),
  [L1–L10], [`ADM.tla` / `ADM.cfg` (3 harts, 2 enclaves)], [No counterexample],
  [E1, E2], [same], [No counterexample. E1 is a state invariant (`E1_Confidentiality`) and a step property at entry (`E1_RevokedBeforeEnter`); E2 is a step property (`E2_Integrity`)],
  [X1], [same], [Holds by construction: the range of permissions has no X. X2–X4 are checked in the implementation model (Section 10.3)],
  [Concurrency], [same], [TLC explores every interleaving, so the results above hold for any order; each transition of Section 5 is treated as atomic],
  [K1, K2, and the consequences of K1], [`ADMRegions.tla` / `ADMRegions.cfg` (2 harts, 2 enclaves, 5 pages)], [No counterexample. The UTM is not placed (it lies under the lowest-priority entry, so the ADM entry wins where they overlap). The overlap check of the implementation is checked in Section 10.4],
  [K3], [—], [The TOR / NAPOT encoding is an implementation matter. The model assumes that an entry matches exactly its own region; the implementation is checked with CBMC in Section 10.4],
  [K4], [—], [Holds by construction because transitions are atomic; the implementation is checked in Section 10.4],
  [K6], [same], [An assumption in the design model (the guard of RevokeDone). Confirmed that L3 is violated when the guard is removed],
  [V1], [—], [The safety of the SM itself; checked with CBMC in Section 10.4],
  [V2], [—], [A check of the sample validation function; checked with CBMC in Section 10.4 (bounded)],
)

That the checks are not vacuous is confirmed in two ways.

- *Reachability*: all of the following are reached: resumption after a writable share passes validation, two enclaves running at the same time, a shared ADM writable from a hart running another enclave, an intermediate state of revocation, and a state where validation fails.
- *Mutation tests* (done on the model of an earlier version): violations are detected for each of the following: skipping the revocation phase (L4), not waiting for every hart to revoke (L3), not checking the contents (E2), and omitting the overlap check against other enclaves (K1 and the isolation of private memory).

== 10.2 Proofs of the design model in Rocq

The proofs are in `verif/rocq/`. `make prove` checks every proof and confirms that no theorem depends on an axiom (every `Print Assumptions` reports "Closed under the global context").

What is proved is E1, E2 and the intermediate properties (L1–L10). The invariant consists of 13 clauses that state L1–L10, and Appendix A maps their IDs to the Rocq record fields. `ADMRegions.v` supports the premises K1 and K2; the proofs of E1 and E2 do not use it. `SUMMARY.en.pdf` explains the proof, and `PROOF.en.pdf` gives it as figures of natural deduction.

The difference from TLA+ is the scope of the guarantee. Harts, enclaves, ADM contents and metadata are arbitrary types (the only assumption is that equality of harts and of enclave IDs is decidable), and the structural predicate WF is kept as an arbitrary predicate. The TLA+ model fixed WF(d, m) to d = m. The results below therefore do not depend on the size of the configuration.

The method is as follows. The transitions of `ADM.tla` are transcribed as an inductive transition relation `step`, and an inductive invariant `Inv` is shown to hold initially and to be preserved by every transition. L1–L10 and E1 are derived from `Inv`. The part of E1 at entry and E2 are stated as theorems about one step from a reachable state. Appendix A gives the definitions and theorems as formulas. The source of the proof figures is `docs/PROOF.en.typ`, and the figures are generated by `docs/prooftree.py`. `make prove-figures` writes the figures as Rocq lemmas and checks them.

#table(
  columns: (3fr, 3fr, 10fr),
  table.header([*Property*], [*File*], [*Result and treatment*]),
  [L1–L10], [`ADM.v`], [Proved],
  [E1, E2], [`ADM.v`], [Proved. E1 is a state property and a step property at entry; E2 is a step property at entry and holds for any validation predicate],
  [X1], [—], [Holds by construction: the range of permissions has no X],
  [Concurrency], [`ADM.v`], [The transition relation admits every interleaving, so the results above hold for any order. As in TLA+, each transition is atomic],
  [K1, K2, and the consequences of K1], [`ADMRegions.v`], [Proved. Addresses are an arbitrary type and regions arbitrary non-empty sets; contiguity and alignment are not used],
  [K6], [—], [An assumption, as in TLA+ (the guard of RevokeDone)],
)

Notes:

- *The invariant*: some of L1–L10 are not inductive alone. `Inv` splits L1 into two clauses (a hart that runs or enters an enclave is its runner; if there is a runner, the state and the phase agree with it) and L8 into three (no stop is recorded right after creation; after a stop that grants write access the sharing state is RW; after a stop that does not, it is not RW), which gives 13 clauses.
- *Correspondence with TLA+*: `ValidatePass` and `ValidateFail` name the runner in their guard (`runner s e = Some h`). On reachable states this agrees with `runner[e]` of TLA+.
- *Coverage of the model with regions*: `step_cases` in `ADMRegions.v` shows that every transition of the design model is a Create, a DestroyFree, or a transition that keeps the set of existing enclaves. The transitions of the model with regions therefore cover every transition of the design model.
- *Non-vacuity*: ensured by the reachability checks of TLA+ on the same model (Section 10.1).
- *Checking time*: `ADM.v` takes about 3 minutes, because a generic automation tactic case-splits every pair of transition and invariant clause.

== 10.3 Checking the implementation model

`make check-impl` checks both multi-hart configurations and a one-hart configuration with two UIDs and two shapes. Its action witnesses inspect entry and rejection at the validation step. The results are under "Results" in this section.

The specification is in `verif/tla/ADMImpl.tla`. It is a module independent of the design model (`ADM.tla` and the others), which is left unchanged. It follows `enclave.c`, `adm.c`, `ipi.c`, `pmp.c` and `sm.c` in `sm/src/` and OpenSBI 1.1, and splits the transitions where the code drops the lock or crosses harts.

The main points of the model are as follows.

- *PMP*: represented by the ADM entry of each hart (NONE / R / RW / unset). An unset entry falls through to the lowest-priority OS region, which grants everything to the host context and nothing to an enclave context. The properties are stated on this effective permission.
- *IPI and HSM*. A global update records the permission, samples the interruptible mask one hart at a time, applies the update on the selected harts (including the caller), then handles re-sends. Hart startup and suspension may interleave with these steps. The `atomic` comparison setting combines them in a single transition. Only the host calls HSM (the SM refuses calls from an enclave; Section 8 \#18).
- *Failed create*. When create fails after `pmp_set_global` (`CreateFail`), it clears the metadata, sends `pmp_unset_global` to every hart, and then releases the eid (`CreateFree`).
- *Stops*: each of the three stops is split into a transition that changes the state under the lock and a transition that performs `context_switch_to_host` outside the lock (`StopSwitch`). The latter reads `share` as it is at that moment.
- *ADM validation*. Each abstract image has a header validity bit, a set of UID and shape descriptors, and a payload. A shape represents type, offset and size constraints. The all-zero image has an invalid header. Initial validation and validation after writable sharing use the stored slots. E2 checks the metadata originally supplied by the caller.
- *Properties*. L1 checks the state, thread count and uniqueness of the hart entering or executing the enclave. L3 covers every validation phase, including the return from a read-only share. L9 compares stored slots against the caller’s metadata throughout an owned writable share. X3 checks safety after failure. Eventual completion of destruction would require a separate progress property.
- *Fix flags*. The flags select lifecycle and PMP variants. All configurations use the same structural validation predicate. For the hart-restart fix, `RestoreAt` selects where to restore permissions.

#table(
  columns: (3fr, 1fr, 8fr),
  table.header([*Flag*], [*Difference*], [*Fix*]),
  [`FixValidateFail`], [\#1], [Destroy an enclave that failed validation],
  [`FixStaleMeta`], [\#5], [Replace all the metadata on every stop (clear it for NULL), and clear it also on resumption from a read-only share],
  [`FixNullRW`], [\#12], [Reject a writable share with NULL metadata, and a call while not RUNNING, before changing the state],
  [`FixShareType`], [\#6], [Reject an out-of-range `share_type` before changing the state],
  [`FixDestroyGuard`], [\#11], [Accept destroy only in FRESH or STOPPED],
  [`FixHartRestart`], [\#7], [Record, per region, the value `pmp_set_global` / `pmp_unset_global` set on every hart, and program the ADM entries of a restarted hart from these records. `RestoreAt` selects where],
  [`FixNonRetSuspend`], [\#7], [The SM registers its own HSM device, which refuses non-retentive suspend],
  [`FixStopping`], [\#13], [A stop sets STOPPING under the lock, and STOPPED only after `context_switch_to_host` is done. No resume or destroy is accepted while STOPPING],
)

=== How \#7 is fixed

`RestoreAt` takes one of three values. The fixed version (`ADMImplFixed.cfg`) uses `init_resend`, which needs no change to OpenSBI.

#table(
  columns: (2fr, 9fr),
  table.header([*`RestoreAt`*], [*Meaning*]),
  [`init_resend`], [The restarted hart programs its entries from the records in `sm_init(false)` (OpenSBI's `final_init`). At that point the hart is START_PENDING, and OpenSBI restricts IPI targets to STARTED / SUSPENDED harts, so later updates do not reach it. Therefore `send_and_sync_pmp_ipi`, after the usual round, sends the update again to the harts that were outside the mask of that round, waiting while a hart is START_PENDING. An `mb()` separates writing the record from reading the hart states. No change to OpenSBI is needed],
  [`init`], [Program the entries in `sm_init(false)` only, without re-sending],
  [`started`], [Add a hook to OpenSBI and program the entries after STARTED, just before the switch to S-mode. Needs an OpenSBI patch],
)

The constant `Resend` selects the targets of the re-send. The fixed version uses `mask`.

#table(
  columns: (2fr, 9fr),
  table.header([*`Resend`*], [*Targets of the re-send*]),
  [`mask`], [Every hart that was outside the mask of the round. The sender waits until the hart is no longer START_PENDING and sends (OpenSBI drops a hart that is not interruptible)],
  [`state`], [The harts that are START_PENDING when the re-send loop looks at them. The first version of the fix did this],
  [`atomic`], [The whole `pmp_set_global` is one transition, as in the earlier model],
)

`state` has a race. A restarting hart programs its entries from the records; the sender then reads the mask; the hart becomes STARTED before the re-send loop looks at it. The hart is in neither the mask nor the re-send. OpenSBI sets STARTED after `final_init` (`sm_init`, including console output), so the window exists. `atomic` takes the read of the mask and the loop as simultaneous and does not explore this race.

A hart woken from non-retentive suspend does not go through `final_init`, so `init_resend` and `init` cannot restore its entries. OpenSBI's `hart_resume` hook is called before `sbi_hart_pmp_configure` and cannot be used either. `FixNonRetSuspend` therefore refuses non-retentive suspend altogether. The SM registers an HSM device with `sbi_hsm_set_device` in `sm_init(cold)`. Its `hart_suspend` returns an error other than `SBI_ENOTSUPP` for a non-retentive type (OpenSBI does not fall back to its default implementation) and `SBI_ENOTSUPP` for a retentive type (the default `wfi` is used). `hart_start` and `hart_stop` are not provided. If another HSM device is already registered, the SM cannot protect the ADM and stops booting. The generic, fu540 and mpfs platforms of OpenSBI 1.1 register no HSM device, and the default non-retentive suspend only executes `wfi` without powering the hart down, so refusing it costs nothing in practice.

=== Results

Unless stated otherwise, the configuration has 2 harts and 1 enclave.

- *Implementation before the fix* (`make impl-original`): every one of the 17 properties has a counterexample.
- *Current implementation* (`make impl`; every difference fixed, the same configuration as the fixed version): all 17 properties hold.
- *Before fixing \#1, \#5, \#7 and \#13* (\#6, \#11 and \#12 fixed): L2–L7, L10, E1, E2, X2 have counterexamples due to \#7 and \#13, X3 in its design form due to \#1, and L9 and E2 due to \#5. Fixing \#7 alone leaves the same properties violated through \#13.
- *Fixed version* (`make check-impl`): every property holds in the following three configurations (TLC 2.19).

  #table(
    columns: (3fr, 2fr, 2fr, 2fr, 2fr),
    table.header([*Harts, enclaves*], [*UIDs, shapes*], [*Distinct states*], [*Search depth*], [*Time*]),
    [1, 1], [2, 2], [about 1.59 million], [40], [1 min 52 s],
    [3, 1], [2, 1], [about 528 million], [86], [5 h 24 min],
    [2, 2], [1, 1], [about 951 million], [127], [7 h 43 min],
  )

  The times were measured while other checks were running. TLC tells states apart by 64-bit fingerprints, so a fingerprint collision can make it miss some states. TLC's estimates of that probability (calculated / based on the actual fingerprints) are 0.086 / 0.032 with 3 harts, 0.20 / 0.33 with 2 enclaves, and below 10#super[-5] with 1 hart.

  All 16 reachability witnesses are reached.
  - Seven state witnesses (2 harts, 1 enclave): resumption after a writable share, execution while a hart is stopped, validation failure, a hart restart during a writable share, a stop in the middle of its switch, a revocation waiting to be re-sent, a failed create.
  - Nine witnesses on the validation step (1 hart): the first entry with an ADM that has no region, entry after a writable share with empty metadata, rejection of the all-zero ADM, acceptance of an ADM with two regions, rejection of an ADM whose UIDs match but one of whose shapes differs, rejection when the metadata repeats a UID, rejection of a shape mismatch, entry after a read-only share, acceptance of an ADM in which only the payload changed.
- *Targets of the re-send* (`make impl-resend`; only `Resend` of the fixed version is changed): with `state`, L2–L7, L10, E1, E2, X2 are violated. With `atomic`, all 17 hold and the race is not visible.
- *Ways to fix \#7* (`make impl-ablation` and `make impl-restart`; only the \#7 part of the fixed version is changed):

  #table(
    columns: (4fr, 3fr, 6fr),
    table.header([*`RestoreAt`*], [*Non-retentive suspend refused*], [*Result*]),
    [`init_resend` (no change to OpenSBI)], [yes], [All 17 hold (the fixed version)],
    [`init_resend`], [no], [L2–L7, L10, E1, E2, X2 violated],
    [`init` (no re-send)], [yes], [L2–L7, L10, E1, E2, X2 violated],
    [`started` (OpenSBI patch)], [no], [All 17 hold],
  )
- *Attribution* (`make impl-ablation`): the properties that break when exactly one fix is removed from the fixed version are as follows.

#table(
  columns: (2fr, 1fr, 8fr),
  table.header([*Fix removed*], [*Difference*], [*Properties violated*]),
  [`FixHartRestart`], [\#7], [L2–L7, L10, E1, E2, X2],
  [`FixNonRetSuspend`], [\#7], [L2–L7, L10, E1, E2, X2],
  [`FixStopping`], [\#13], [L2–L7, L10, E1, E2, X2],
  [`FixNullRW`], [\#12], [All 17],
  [`FixDestroyGuard`], [\#11], [All 17],
  [`FixStaleMeta`], [\#5], [L9, E2],
  [`FixValidateFail`], [\#1], [X3 (design form only; the weaker form holds)],
  [`FixShareType`], [\#6], [None],
)

Without `FixDestroyGuard`, the counterexample to L9 goes through the failure path of create (the transitions added to the model with the fix of \#17): a destroy accepted during a create and the cleanup of the failed create both run on the same eid.

=== Main counterexamples

+ *Hart restart through HSM (\#7)*: when the host stops a hart with hart_stop and starts it again with hart_start, only the SM and OS regions are programmed on that hart. The host on that hart gets full access to all memory through the OS region. It can read and write the ADM even while the enclave runs on another hart, which violates L4 and E1 (presumably the EPM as well). The host alone suffices; no cooperation from the enclave is needed. Inherited from the original Keystone. Waking from non-retentive suspend has the same effect.

  Programming the entries of the restarted hart in `sm_init(false)` is not enough (`RestoreAt = init`). The hart finishes doing so while still START_PENDING and misses every `pmp_set_global` other harts issue before it becomes STARTED. For example, right after an enclave is created, or right after a resume revokes a share, that hart alone becomes STARTED with a stale permission.

  Choosing the targets of the re-send by the state the loop sees is not enough either (`Resend = state`). The counterexample: hart A restarts and programs its entries (START_PENDING). Hart B starts the `pmp_set_global` of a create, and A is not in the mask. A becomes STARTED. The loop of B sees that A is not START_PENDING and skips it. A has no entry for the new enclave, and the host on A can read and write the ADM while the enclave runs.
+ *Race between a stop and a resume (\#13, new)*: between the moment a stopping hart drops the lock and the end of its `context_switch_to_host`, the host can, from another hart:
  - resume the enclave. The revocation of the resume (`pmp_set_global(NO_PERM)`) completes first, and the stopping hart then grants RW on every hart. The enclave runs again while host harts hold RW (E1, L3).
  - destroy it and create a new enclave with the same ID. The late `context_switch_to_host` reads the `share` of the new enclave (RW right after create) and grants RW on its ADM on every hart (L2). This also happens with an exit or an interrupt-driven stop, which request no sharing.

  The host only needs to issue a resume or a destroy right after the stop. Though not modeled, the swap of the register context in `threads[0]` also races with the swap on the resume side.
+ *Writable share with NULL metadata (\#12, new)*: `stop_enclave_with_share` rejects this call only after it has set the state to STOPPED (`n_thread = 0`). The enclave receives the error and keeps running. From another hart, the host can then:
  - resume it, so that the same enclave runs on two harts (L1, L4);
  - destroy the running enclave. What the enclave writes after zeroing reaches the host when the region is released (L7, E1).

  The runtime's `dispatch_edgecall_ocall_with_share` passes the arguments of the eapp to the SM as they are, so a single call by the eapp is enough to take this path.
+ *Double destroy (\#11)*: DESTROYING also passes the guard of destroy, so two destroys for the same ID can proceed on two harts at once. The late one zeroes the ADM of a new enclave created with the same ID after the other destroy completed, and unsets its entry. The ADM of the new enclave is exposed to the host while it runs (L4, E1). The host alone suffices, but it needs a timing in which the late destroy interleaves with the creation and execution of the new enclave. Inherited from the original Keystone.
+ *Residual metadata (\#5)*: metadata passed with a stop sharing NONE or RONLY remains and is used by the validation of a later writable share. A region placed by the host with a UID the enclave did not pass this time still passes validation (L9, E2).
+ *Validation failure (\#1)*: the enclave is not destroyed and remains RUNNING with `n_thread = 1`. It never executes again either, so the weaker form of X3 holds. This is limited to a resource problem: the ADM is neither zeroed nor are its PMP entries released.
+ *`share_type` (\#6)*: on its own, it violates no property.

=== Caveats

- The counterexamples are counterexamples of the model. The checks on QEMU are in Section 10.5 (\#7 and \#13). The behavior of OpenSBI is based on reading the 1.1 source used by the build.
- The transitions of the model were compared one by one with the fixed `sm/src` and with OpenSBI 1.1 (the correspondence is in Section 9). \#17 and \#18, found by this comparison, have been fixed. The differences listed below are either ones in which we judge the model to be wider than the code, or ones the model leaves out. That the model is wider is argued, not checked with TLC.
- The EPM and the UTM are not modeled. The part of create before the call of `pmp_set_global` is one transition. A failure before that point changes no state (K4). Every enclave of the model has an ADM, and a region belongs to exactly one enclave, so the model cannot tell the code before the fix of \#17 from the code after it. \#17 is checked with CBMC in Section 10.4.
- The model assumes the ordering provided by `pmp_lock` and `mb()`. Mask sampling and first-round delivery each use an arbitrary hart order. The eligibility check at delivery abstracts OpenSBI’s internal filtering of the sampled mask.
- `sbi_ipi_send_many` reads the mask again just before sending. The model has no such step. The result differs only for a hart that left the mask and came back between the two reads. In the fixed version, the only way back into the mask is a restart (non-retentive suspend is refused), and a restarted hart programs its entries from the record written before the first read, so the result is the same.
- A hart running an enclave first stops the enclave when it takes a machine-mode software interrupt (`sbi_trap_hack.c`). It processes the PMP update after returning to the host. The model also includes an update received while the enclave keeps running. The behavior of the code is in the model as the transitions `StopInvoluntary`, `StopSwitch` and `GDeliver`, in this order.
- STOP_PENDING of hart_stop is merged into the transition to STOPPED. A hart in STOP_PENDING is not in the mask and runs no S-mode code.
- If the target hart stops after the mask is read, the sender may wait for the synchronization forever: the stopped hart does not process the request, and OpenSBI 1.1 resets the request queue when the hart restarts. The model skips such a delivery and does not represent this wait. It is a matter of progress, not of safety, and only the host itself can cause it.
- The re-send loop looks at the harts in numerical order; the model looks at them in any order.
- The race of the re-send has a narrow time window; reproducing it on QEMU was not attempted.
- The fix flags model one possible fix each; they are not fixes of the implementation. Every modeled difference (\#1, \#5, \#6, \#7, \#11, \#12 and \#13) is also fixed in the implementation.

== 10.4 Checking the implementation with CBMC

The harnesses are in `verif/cbmc/`. `make cbmc` checks `validate_adm_regions` of `sm/src/adm.c`, the enclave-side library of `sdk/src/edge/adm.c` and the region allocator of `sm/src/pmp.c` as they are with CBMC.

=== The validation function (V1, V2)

For `validate_adm_regions`, the ADM is memory of size S (below 2#super[40]) with arbitrary contents, and the metadata are 16 arbitrary entries. The harnesses compute in 128 bits so that wrap-around cannot hide a violation.

#table(
  columns: (2fr, 4fr, 8fr),
  table.header([*Property*], [*Harness and bounds*], [*Result*]),
  [V1], [`v1.c`; any S > 0, at most 16 regions, any metadata], [No read outside the ADM, no write to the ADM, no overflow, termination (the loops are unwound far enough)],
  [V2], [`v2.c`; S at least the ADM header, at most `N_MAX` regions, distinct metadata UIDs], [W1–W12 hold (checked with `N_MAX` = 2–6). A valid ADM with two regions is shown to exist, so the check is not vacuous. Metadata with a duplicated UID is checked separately never to be accepted (`-DDUP_META`, `N_MAX` = 2)],
)

Before the fix, the following counterexamples were found (`N_MAX` = 2).

- V1: overflow of `data->offset + data->size` (\#4) and of `meta.size` times the element width. With S smaller than the ADM header, the header is read out of bounds, but an ADM is page-granular, so this does not happen in practice.
- V2: W2 (duplicate UIDs, a missing expected region; \#2), W3 (a region header overlapping the ADM header), W4 (overflow; \#4), W6 (headers overlapping each other, headers and data, data and data; \#4), W7 (the type is not compared; \#3), and W9 (overflow of the multiplication). W1, W5 and W8 held.

W4 has the largest effect on enclaves that use the enclave-side library. Writing a huge `size` into a region of a variable-length array type makes `offset + size` wrap around and pass validation. The library trusts this `size`, so the enclave reads and writes outside the ADM.

The fix (`adm.c`):

- Compare the number of regions with the number of used metadata entries, and reject duplicate and unknown UIDs (W2).
- A region header lies after the ADM header, inside the ADM, and does not overlap the previous one (W3, W5, W6).
- Check the range of a data body as `size > S || offset > S - size` (W4), and that it overlaps neither the ADM header, nor any region header, nor any other data body (W6).
- Compare the type in the region header with the metadata (W7), and the size by division (W9).
- Check that a data body follows its region header (W10), that `free_list` lies after every region (W11), and that the region headers and `free_list` are at multiples of 8 (W12) (\#16).
- Read each field of the ADM once.
- New error codes `ADM_REGION_COUNT_MISMATCH`, `ADM_INVALID_UID`, `ADM_TYPE_MISMATCH`, `ADM_HEADER_NOT_ADJACENT`, `ADM_MISALIGNED` and `ADM_INVALID_FREE_LIST`.

The validation function before W10–W12 were added has counterexamples for these three conditions (`N_MAX` = 2). The first ADM, built by the host-side SDK, and the ADMs built by the corrected library pass the checks including W10–W12 (next subsection and Section 10.5). The runtime passes every region as metadata on each stop.

Bounds: V2 holds for at most 6 regions (about 68 minutes with 6). Each condition relates at most two regions, so a larger bound is not expected to reveal a new kind of violation, but this is not proved. With 16 regions, the many reads at symbolic positions kept the check from finishing. V1 covers up to 16 regions (about 28 minutes).

`v2_examples.c` adds four cases. With empty metadata it checks rejection of an all-zero header and acceptance of a well-formed empty ADM. With two regions it checks acceptance with matching metadata and rejection after changing only the second metadata offset. All four give the expected result.

=== The enclave-side library (\#16)

`admlib.c` starts from any ADM that the validation function of the SM accepts (with any metadata), calls one of `adm_new_region`, `adm_set_bytes`, `adm_remove_region` and `adm_reset` of `sdk/src/edge/adm.c` once with any arguments, and checks the following. The validation function is that of `sm/src/adm.c`, as it is.

- The driver checks each integer size S from the header size through `S_FIX`, running each of the four operations in a separate process. Each run uses a fixed array of exactly S bytes. CBMC checks accesses against that object boundary.
- Each retained region can be found by UID and retains its size, header offset and data offset, including when its size is zero. For nonempty regions the harness also checks preservation of an arbitrary byte.
- After the operation, the ADM passes validation again with the metadata of `adm_gen_type_info`: the library preserves WF.
- An added region is inside the ADM and is found by its UID. With `adm_set_bytes`, the region holds the given bytes.
- After `adm_reset`, there is no region, everything after the header is 0, and the ADM passes validation (the other regions are not required to remain).

The region to add has a non-zero UID and a size that fits its type. The `memset` and `memcpy` models assert that the SDK's destination range lies inside the ADM and, except for reset, after its header. A copy also requires a separately allocated source readable for the requested length. The models scan the ADM in a fixed order and update exactly the bytes in the requested range.

With the current harness and a bound of two initial regions, every property holds in all 260 runs: the 65 ADM sizes from 272 to 336 bytes, each with the four operations (CBMC 6.8.0). The five reachability runs reach these eight witnesses: a region is added, a zero-length region is kept, bytes are set, a zero-size set is rejected, a region is removed, a region before another one is removed, an ADM with a region is reset, and an operation completes on an ADM shorter than `S_FIX`.

Almost all of the time goes to `adm_set_bytes`. From 296 bytes, where a region fits, one run takes 20 to 40 minutes; the other three operations finish within 4 minutes. The sweep amounts to about 19 hours of sequential runs and took 2 hours 45 minutes with eight parallel jobs (`LIB_JOBS=8`). The peak RSS was 11.1 GiB for `adm_set_bytes` at 336 bytes and at most 4.4 GiB for adding and removing at that size. The per-process address-space limit (`LIB_MEMORY_GIB`) defaults to 16 GiB. With 8 GiB, `adm_set_bytes` at 297 bytes (peak RSS 7.8 GiB) does not complete. Times and memory were measured while other checks were running.

The table records measurements from the older harness. SDK operations were reachable only when S equalled `S_FIX`, and the preservation check could only select nonempty regions.

#table(
  columns: (3fr, 2fr, 8fr),
  table.header([*Regions before the operation*], [*`S_FIX`*], [*Previous harness result*]),
  [at most 1], [304], [Every property holds (about 4 minutes). An addition, a setting of bytes, a removal, and a reset of an ADM with a region are reached],
  [at most 2], [336], [Every property holds (about 9 minutes). In addition to the above, the removal of a region other than the last is reached],
  [at most 4], [512], [As above (about 90 minutes)],
  [at most 6], [640], [As above (about 7 hours 46 minutes)],
)

The times include the reachability runs. `make cbmc` uses the setting of the second row (`LIB_N` and `LIB_S` change it). With the library and the validation function before the fix, the setting of the first row gives counterexamples, including writes outside the ADM (34 of 644 properties, with the harness for addition and removal only).

This check found two more errors, both fixed.

- An ADM with a region header at an offset that is not a multiple of 8 passed validation, and removing its last region left `free_list` misaligned. The position of the region headers was added to W12. The SM reads the region headers in M-mode too, so aligned headers are also what the SM wants.
- `adm_gen_type_info` and the runtime put the size in bytes into the metadata. The SM compares the size of a static-length array (`STATIC_ARR_16/32/64`) as a number of elements (`SizeOK`, Section 6.2), so that an ADM with a region of these types always failed validation after a writable share. The library now gives the number of elements, and the runtime calls `adm_gen_type_info`.

Bounds: the number of regions and the size of the ADM are small (table above). The allocator inside the ADM (`adm_alloc.c`) is out of scope (Section 1.2). The library trusts the result of validation when it walks the ADM. "Nothing is written outside the ADM" is therefore a result that assumes the sample validation function (a bounded check). An enclave that does not rely on the result of validation has to check `offset` and `size` itself.

A removal does not move the other regions. Before the fix it moved the later regions down, which invalidated, on every removal, the pointers into them, the offsets inside the ADM passed to the host, and the pointers kept by the allocator. In exchange, the space of a removed region that is not the last one is reused only once all the later regions are removed. The region the runtime uses for syscalls is normally the last one, so such holes do not accumulate.

The host-side SDK (`sdk/src/host/AdditionalDataMemory.cpp`) was also wrong. When it builds the first ADM, its estimate of the required size is smaller than the layout it writes, and it writes past the end of an ADM that is almost full (regions of 64 and 16 bytes in an ADM of 400 bytes go 8 bytes past the end; confirmed with a unit test). The memory written is the host's own and no property of Section 7 is concerned; the check now uses the same computation as the layout.

=== PMP region allocation (K1–K4)

`pmp_regions.c` includes `sm/src/pmp.c` as it is and replaces the PMP CSRs with arrays (with the patched OpenSBI headers the SM is built with). After the SM and OS regions are created as in `sm_init`, K arbitrary operations follow (allocation with `PMP_PRI_ANY` or `PMP_PRI_BOTTOM`, or a free of any region but the SM and OS regions). Then, for any region created with `PMP_PRI_ANY` / `PMP_PRI_TOP`, the harness checks the following, with 56-bit physical addresses and 54-bit pmpaddr.

- K1: its address range overlaps no other region but the OS region.
- K2: its entries come after the SM entry and before the OS entry.
- K3: it shares no entry with another region. Programmed alone, its entry matches exactly `[addr, addr + size)` (by the RISC-V TOR / NAPOT matching rules).
- K4: when an allocation fails, `reg_bitmap` and `region_def_bitmap` are unchanged.

Before the fix, K2 and K3 (shared entries) had counterexamples (Section 8 \#14): allocate and free a UTM, allocate three TOR regions (registers 1–6), and the next NAPOT region receives register 7, shared with the OS. After the fix, which leaves the lowest-priority register out of the search for `PMP_PRI_ANY`, every property holds with K = 6 (about 27 minutes) and K = 8 (about 88 minutes). Both TOR and NAPOT regions, and frees in an order other than that of the allocations, are reached. The encoding of K3 (the TOR lower-bound register, the NAPOT mask) and K4 held before the fix.

Of the cleanup of `create_enclave` on failure, the side of the PMP regions was checked by code reading: it frees the regions it allocated in reverse order and unsets the entries it set on every hart before releasing the eid. The side of the enclave table is checked with CBMC under "Enclave table" below.

=== Addresses in SBI arguments (H8, \#15)

`h8.c` calls one of the SBI functions of `sm-sbi.c` (create, destroy, run, resume, attest, sealing key, stop, exit, stop with sharing, plugin, random) once, with arbitrary arguments and an enclave table with arbitrary contents. `enclave.c`, `sm-sbi.c` and `plugins/` are the real code; the PMP, the context switch, key derivation and signing, the validation function and the hash are stubs. The only object that stands for physical memory is the EPM of the calling enclave, so the pointer check fails if the SM reads or writes an argument value as an address. The harness checks the following.

- The copy through MPRV (`copy_to_sm`, `copy_from_sm`) reads and writes, on the side of the SM, only inside the buffer (the address on the side of the caller is checked by the PMP with the privilege of the caller).
- Key derivation and signing read and write only inside the EPM of the caller or inside the SM. The identifier is at most 1024 bytes long.
- `sbi_memset` is applied only inside a range registered as a PMP region (the UTM at creation, the EPM and the ADM at destruction).

#table(
  columns: (4fr, 8fr),
  table.header([*Check*], [*Result*]),
  [`h8.c`. Each entry of the enclave table (`EID` = 0 to 15) and ids outside the table (16, 2#super[32] − 1)], [Every property holds (529 properties each, 1 to 3 minutes per run). The derivation of a sealing key, the output of a report, creation, destruction, a stop with metadata and the output of a plugin are reached],
  [`mprv.c`. The copy loops of `mprv.h`. At most 80 bytes, every combination of the alignments of the two addresses], [The copy proceeds in order without a gap, stays inside the length, stops at a failure, and covers the whole length on success. An aligned and an unaligned copy are reached],
  [Control: the SM without the check of `get_sealing_key` (`verif/qemu/unfix-15.patch`)], [`h8.c` fails (7 properties, among them the destination of the key, the source of the identifier and the length of the identifier)],
)

The index into the enclave table is a constant in each run (the check does not finish with a symbolic one). `make cbmc` uses `EID` = 0, 15, 16 (`H8_EIDS` changes it). In the check of the copy loops, the addresses are represented by values below 8 (the loops use the addresses only to decide the alignment).

=== Enclave table (K4, \#17)

With `TABLE` defined, `h8.c` checks the following instead of H8: if every free entry (`state = INVALID`) is clear before the call, every free entry is clear after one call of any SBI function with any arguments. A clear entry is one as `enclave_init_metadata` leaves it: it has no region (every `regions[]` is `REGION_INVALID`) and no ADM settings (`adm_default_protection = DEFAULT_NOPERM`, every `type_info` unused). `create_enclave` writes these fields only for the regions and the ADM it creates. The other fields are written by every create, or are used only with an ADM region. The check covers a failed create (allocation of a PMP region, `platform_create_enclave`, hashing), destroy, and the destruction after a failed validation.

#table(
  columns: (4fr, 8fr),
  table.header([*Check*], [*Result*]),
  [`TABLE` of `h8.c`. `EID` = 0, 15, 16], [Every property holds (557 properties each, 13 to 37 minutes per run). A create with an ADM that fails after writing the entry, a destroy, and the destruction after a failed validation are reached (`EID` = 0)],
  [Control: the SM without `clear_enclave_metadata` on the failure path of create (`verif/cbmc/unfix-17.patch`)], [Fails with `EID` = 0 (a free entry keeps a region or ADM settings)],
)

The times were measured while TLC was running.

== 10.5 Checks on QEMU

`verif/qemu/run-tests.sh [BIOS]` boots the image of `run-virt` on a fresh overlay (with the SM replaced by `BIOS` if given), copies the test apps `admfail.ke` and `admpeek.ke` into it, and runs them.

- `admpeek` (\#7): after creating an enclave, stop and restart a CPU with CPU hotplug, and read the host's mapping of the ADM from that CPU.
- `admfail` (\#1): while the enclave shares the ADM read-write, the host breaks the ADM header. Validation fails on resume and the SM destroys the enclave. The check is whether the destroy by the SDK then succeeds.

#table(
  columns: (4fr, 6fr, 6fr),
  table.header([*Check*], [*Fixed SM*], [*SM before the fixes (`ee980f5`)*]),
  [`admpeek` (CPU 1, CPU 3)], [Access to the ADM faults before and after the restart], [After the restart, the host reads the ADM (\#7 reproduced)],
  [`admfail` (not broken)], [Completes normally], [Completes normally],
  [`admfail` (broken)], [The SM destroys the enclave (`exceeded maximum number of slot`), and the SDK's destroy succeeds. Eight repetitions do not exhaust any resource], [The SM keeps the enclave; later creations fail],
)

With the fixed SM, enclaves pinned to a restarted CPU (`hello-adm.ke`, `admfail.ke`) also run. The results of the table are the same with the SM after the correction of the re-send. \#13 is covered in the next subsection. For \#15, the eapp of `admfail` asks for a sealing key through the unmodified runtime. The fixed SM returns a key for an 8-byte identifier and refuses a 2000-byte one; the SM before the fix of \#15 (`fb37c88`) accepts 2000 bytes as well. The unmodified runtime cannot pass an address outside the EPM (it only passes its own buffers). So `verif/qemu/run-seal.sh [BIOS]` rebuilds `admfail` with a runtime that passes the start of the UTM as the destination of the key (`verif/qemu/seal-outside.patch`) and runs it. The fixed SM refuses the request. The SM without the check of `get_sealing_key` only (`verif/qemu/unfix-15.patch`) accepts it, and the key is written to the UTM. For \#16, the eapp of `admfail` makes a region after the region the runtime uses for syscalls, and checks its position and contents after the next syscall (for which the runtime removes its region and makes it again). After the fix, both are kept and the following resume from a writable share succeeds. With the library and the SM before the fix (`fb37c88`), validation fails (`region are overlapped`) although the host does not break the ADM, and the enclave is destroyed. `iotest-adm.ke` and `iotest-adm-nocpy.ke`, which delegate file I/O through the ADM (the latter with the allocator inside the ADM), also run with the fixed SM, library and runtime. The new driver assumes the fixed SM (with an SM before the fixes, the driver frees memory the SM still protects after a validation failure).

=== The race between stop and resume (\#13)

`verif/qemu/run-race.sh [BIOS]` runs `admrace.ke`. The eapp stops with the ADM shared for writing, then stops without a share, in a loop. The host issues resume from two threads (CPU 1 and CPU 2). While one of them runs the enclave up to the stop with the share, the other keeps issuing resume, so that a resume from another hart arrives right after the stop. The thread whose resume was accepted runs the enclave alone up to the stop without a share, and reads the ADM from every CPU there. While the enclave is stopped without a share, no CPU may be able to read it. At the start, without a race, the program checks that every CPU can read the ADM during a stop with the share and that no CPU can during a stop without a share.

#table(
  columns: (5fr, 11fr),
  table.header([*SM*], [*Result*]),
  [Fixed], [20,000 checks complete, and the ADM is never readable (in both of 2 runs)],
  [Only the fix of \#13 removed (`verif/qemu/unfix-13.patch`)], [In all of 5 runs, the CPU running the enclave stops answering within seconds of the start (Linux reports a hard LOCKUP). No run reaches 1,000 checks],
)

With the SM without the fix, the stopped hart was inspected through the QEMU monitor (once): it is halted in M mode, `mcause` is an instruction access fault, and `mepc` and `mtval` are an address of the runtime (`0xffffffffc0000040`). The register context of the enclave and the PMP setting of that hart disagree. The likely cause is that a resume was accepted before `context_switch_to_host` of the stopping side finished, and the two switched `threads[0]` and the PMP concurrently (the race on the register context that Section 10.3 mentions as not modeled).

So the cause of \#13 (a resume accepted in the middle of a stop), and that the fix removes it, are confirmed on QEMU. The PMP exposure of the model's counterexample (the host holds RW after the enclave is resumed) was not observed, because the machine stops before it.

== 10.6 Remaining work

+ The hash of the EPM (`validate_and_hash_enclave`, which walks the page table) and the assembly of the copy (`mprv.S`), which are stubs in the check of H8 (Section 10.4), are not checked for the range they read and write.
+ The checks on QEMU of Section 10.5 have not yet been run on the SM with the fixes of \#17 and \#18.

#rocq-appendix("en")
