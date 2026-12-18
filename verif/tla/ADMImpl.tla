------------------------------- MODULE ADMImpl -------------------------------
(***************************************************************************)
(* Implementation model of ADM / Protected Sharing (MODEL.typ Section 8).  *)
(*                                                                         *)
(* This module is independent of ADM.tla: the design model is left as it  *)
(* is.  It follows sm/src/enclave.c, adm.c, ipi.c, pmp.c and sm.c of this  *)
(* repository and OpenSBI 1.1, with the steps split where the code drops  *)
(* the enclave lock or crosses harts:                                      *)
(*                                                                         *)
(*   create_enclave   Create (ALLOCATED) -> CreateDone (FRESH), or         *)
(*                    -> CreateFail (unset) -> CreateFree (INVALID)        *)
(*   run_enclave      RunBegin (lock) -> RunValidate (+ enter)             *)
(*   resume_enclave   ResumeBegin (lock) -> ResumeRevoke -> ResumeValidate *)
(*                    (+ enter)                                            *)
(*   destroy_enclave  DestroyBegin (lock) -> DestroyZero -> DestroyUnset   *)
(*                    -> DestroyReset                                      *)
(*   stop_enclave, stop_enclave_with_share, exit_enclave                   *)
(*                    StopInvoluntary / StopShare / Exit (lock)            *)
(*                    -> StopSwitch (context_switch_to_host, unlocked)     *)
(*                    -> StopDone                                          *)
(*   pmp_set_global, pmp_unset_global (send_and_sync_pmp_ipi)              *)
(*                    GBegin (record) -> sample mask -> GDeliver per hart  *)
(*                    (including self) -> GLook / GSend -> GDone           *)
(*   HSM (OpenSBI 1.1 sbi_hsm.c, sbi_init.c)                               *)
(*     hart_start   STOPPED -> PENDING -(sm_init(false))-> PENDING_R       *)
(*                  -(prepare_next_jump)-> STARTING -(to S-mode)-> STARTED *)
(*     hart_suspend STARTED -> SUSPENDED -> STARTED (retentive) or         *)
(*                  -> RESUMING -(resume_finish)-> STARTING (non-ret.)     *)
(*     hart_stop    STARTED -> STOPPED                                     *)
(*                                                                         *)
(* PMP: entry[e][h] is the ADM entry of e on hart h: a permission, or      *)
(* "UNSET" when the entry is not programmed on that hart.  An unset entry  *)
(* falls through to the lowest-priority OS region, which grants            *)
(* everything to the host context and nothing to an enclave context        *)
(* (osm_pmp_set).  Eff(e, h) is the resulting S/U-mode permission; a hart  *)
(* that is not running S/U-mode code (not STARTED, or in the SM) has none. *)
(* pmp_set_global reaches only the harts in the interruptible mask         *)
(* (STARTED or SUSPENDED as OpenSBI sees them). Each hart is sampled once, *)
(* the update is then delivered hart by hart, and the HSM state of a hart  *)
(* may change in between (Resend = "atomic" keeps the earlier model, in    *)
(* which the whole call is one step).                                      *)
(*                                                                         *)
(* The constants Fix* select a corrected implementation, one difference   *)
(* of MODEL.typ Section 8 at a time. RestoreAt selects how #7 is fixed     *)
(* when FixHartRestart is TRUE.                                            *)
(*                                                                         *)
(* Abstractions: DEFAULT_NOPERM only; one thread; EPM and UTM are not      *)
(* modeled; the steps of create_enclave before pmp_set_global are one      *)
(* step. ADM contents have a layout, a header validity bit and a payload.  *)
(* WF abstracts the current C validator; byte arithmetic belongs to CBMC.  *)
(* Fix* vary lifecycle and PMP behavior, not the version of the validator. *)
(***************************************************************************)
EXTENDS Naturals, FiniteSets

CONSTANTS
    Harts, EIDs, UIDs, Shapes,
    NSlots,             \* ADM_SLOT_MAX (abstracted)
    Unused,             \* ADM_UID_UNUSED
    FixValidateFail,    \* #1  destroy the enclave when validation fails
    FixStaleMeta,       \* #5  replace all slots on stop, clear them on resume
    FixNullRW,          \* #12 check the arguments and the state before touching
                        \*     the state (RW without metadata, not RUNNING)
    FixShareType,       \* #6  reject an out-of-range share_type up front
    FixDestroyGuard,    \* #11 accept destroy only in FRESH / STOPPED
    FixHartRestart,     \* #7  re-program the enclave entries on a restarted
                        \*     hart from the records rec (where: RestoreAt)
    RestoreAt,          \* #7  "init_resend": in sm_init(false), and senders
                        \*       re-send to START_PENDING harts once STARTED
                        \*     "init": in sm_init(false) only
                        \*     "started": in an OpenSBI hook after STARTED,
                        \*       before the jump to S-mode (needs a patch)
    Resend,             \* #7  which harts the re-send of "init_resend" covers:
                        \*     "state": those START_PENDING when the loop
                        \*       looks at them (the first version of the fix)
                        \*     "mask": those outside the mask of the round
                        \*     "atomic": the call is one step (earlier model)
    NoG,                \* "no pmp_set_global in progress"
    FixNonRetSuspend,   \* #7  an SM HSM device refuses non-retentive suspend
    FixStopping         \* #13 STOPPING until context_switch_to_host is done:
                        \*     no resume / destroy in between

ASSUME /\ NSlots \in Nat \ {0}
       /\ UIDs # {} /\ Shapes # {}
       /\ RestoreAt \in {"init_resend", "init", "started"}
       /\ Resend \in {"state", "mask", "atomic"}

VARIABLES
    state,      \* enclaves[e].state
    nthread,    \* enclaves[e].n_thread
    share,      \* enclaves[e].adm_state_info.share ("BAD": out of range)
    slots,      \* enclaves[e].adm_state_info.type_info
    ctx,        \* context of hart h
    op,         \* SM operation in progress on hart h
    hsm,        \* HSM state of hart h
    entry,      \* entry[e][h]: ADM PMP entry of e on hart h
    rec,        \* rec[e]: last value set on every hart (pmp_set_global /
                \* pmp_unset_global); kept by the #7 fix, unused otherwise
    gs,         \* gs[h]: the pmp_set_global in progress on hart h, or NoG
    mem,        \* ADM contents
    \* ghost variables (as in ADM.tla)
    sentMeta, dead, lastStop, snap

vars == <<state, nthread, share, slots, ctx, op, hsm, entry, rec, gs, mem,
          sentMeta, dead, lastStop, snap>>

Slot     == 1..NSlots
Perm     == {"NONE", "R", "RW"}
EntryV   == Perm \cup {"UNSET"}
ShareV   == {"NONE", "RONLY", "RW", "BAD"}
State    == {"INVALID", "ALLOCATED", "FRESH", "RUNNING", "STOPPED", "DESTROYING"}
Op       == {"none", "create_done", "c_free", "run", "resume_revoke", "resume_validate",
             "stop_switch", "stop_done", "d_zero", "d_unset", "d_reset", "gmask", "gset"}
StopKind == {"none", "share_none", "share_ro", "share_rw", "invol", "exit"}

Host   == <<"HOST", "">>
Enc(e) == <<"ENC", e>>
Sm(e)  == <<"SM", e>>
Ctx    == {Host} \cup {Enc(e) : e \in EIDs} \cup {Sm(e) : e \in EIDs}

HostPerm(s) == CASE s = "RONLY" -> "R"
                 [] s = "RW"    -> "RW"
                 [] OTHER       -> "NONE"

PermRank(p) == CASE p = "NONE" -> 0 [] p = "R" -> 1 [] p = "RW" -> 2
PermLeq(p, q) == PermRank(p) <= PermRank(q)

\* A shape abstracts the type, offset and size constraints for one UID.
Meta == [uid : UIDs, shape : Shapes]
ASSUME Unused \notin Meta
SlotValues == Meta \cup {Unused}
Prov == UNION {[1..n -> SlotValues] : n \in 0..NSlots}
Padded(p) == [i \in Slot |-> IF i \in DOMAIN p THEN p[i] ELSE Unused]
NoSlots == Padded(<<>>)
Active(m) == {i \in DOMAIN m : m[i] # Unused}
Descriptors(m) == {m[i] : i \in Active(m)}
RegionUIDs(rs) == {r.uid : r \in rs}

\* Distinct payloads may have the same layout. Zero is the all-zero image
\* (invalid free-list header); a correctly initialized empty ADM is valid.
Layouts == {rs \in SUBSET Meta : Cardinality(rs) <= NSlots
                                /\ Cardinality(RegionUIDs(rs)) = Cardinality(rs)}
Zero == [headerOK |-> FALSE, regions |-> {}, payload |-> 0]
Data == [headerOK : {TRUE}, regions : Layouts, payload : {0, 1}]
        \cup [headerOK : {FALSE}, regions : {{}}, payload : {0, 1}]

\* Count used slots before discarding order: duplicate UIDs must fail even
\* when two slots contain exactly the same descriptor.
WF(d, m) ==
    /\ d.headerOK
    /\ d.regions = Descriptors(m)
    /\ Cardinality(Active(m)) = Cardinality(RegionUIDs(d.regions))

\* Copy of the first `count` entries (NULL: none); the rest keep their old
\* values, or are cleared (FixStaleMeta).
Overwrite(sl, p) ==
    [i \in Slot |-> IF i \in DOMAIN p THEN p[i]
                    ELSE IF FixStaleMeta THEN Unused ELSE sl[i]]

\* validate_adm_regions, abstracted (see the header).
Valid(e) == WF(mem[e], slots[e])

\* STARTED: running S-mode code.  STARTING: STARTED for OpenSBI but still
\* in M-mode before the jump to S-mode.  PENDING / RESUMING: START_PENDING
\* or resuming, before STARTED.
HsmState == {"STARTED", "STOPPED", "PENDING", "PENDING_R", "SUSPENDED",
             "RESUMING", "STARTING"}
Started == {h \in Harts : hsm[h] = "STARTED"}
\* sbi_hsm_hart_interruptible_mask: STARTED or SUSPENDED (STARTING is
\* STARTED as far as OpenSBI is concerned).
InMask(h) == hsm[h] \in {"STARTED", "SUSPENDED", "STARTING"}

\* S/U-mode permission of hart h on e's ADM.
Eff(e, h) ==
    IF hsm[h] # "STARTED" THEN "NONE"
    ELSE IF ctx[h] \in {Sm(x) : x \in EIDs} THEN "NONE"   \* in M-mode
    ELSE IF entry[e][h] = "UNSET"
         THEN IF ctx[h] \in {Enc(x) : x \in EIDs} THEN "NONE" ELSE "RW"
         ELSE entry[e][h]

Pending(h) == hsm[h] \in {"PENDING", "PENDING_R"}
InSm(h)    == ctx[h] \in {Sm(x) : x \in EIDs}
\* The #7 fix re-sends ("init_resend").
Resending  == FixHartRestart /\ RestoreAt = "init_resend"
\* Resend = "atomic": the harts a call reaches, in one step.
Reached(h) == InMask(h) \/ (Resending /\ hsm[h] = "PENDING_R")

\* A pmp_set_global / pmp_unset_global in progress: region of e, value v;
\* r1: harts of the mask not yet served; todo / wait: harts the re-send
\* loop has not looked at / waits for; k: what the caller does next.
GSet == [e : EIDs, v : EntryV, r1 : SUBSET Harts, todo : SUBSET Harts,
         wait : SUBSET Harts, k : Op]

\* The operation hart h is in (the caller's next step during a global set).
OpK(h) == IF op[h] \in {"gmask", "gset"} THEN gs[h].k ELSE op[h]

\* Hart x processes an IPI now: it runs S/U-mode code, sleeps, or waits in
\* sbi_tlb_request itself (which serves incoming requests).
CanTake(x) == InMask(x) /\ (~InSm(x) \/ op[x] = "gset")

\* Hart h calls pmp_set_global(e, v) (v = "UNSET": pmp_unset_global) and
\* continues with k.  row: e's entries before the call.  The value is
\* recorded before OpenSBI samples the mask. Only the comparison mode
\* "atomic" applies all entries in this step.
GBegin(h, e, v, k, row) ==
    /\ rec' = [rec EXCEPT ![e] = v]
    /\ IF Resend = "atomic"
       THEN /\ entry' = [entry EXCEPT ![e] =
                            [x \in Harts |-> IF Reached(x) THEN v ELSE row[x]]]
            /\ op'    = [op EXCEPT ![h] = k]
            /\ UNCHANGED gs
       ELSE /\ entry' = [entry EXCEPT ![e] = row]
            /\ op' = [op EXCEPT ![h] = "gmask"]
            /\ gs' = [gs EXCEPT ![h] =
                   [e |-> e, v |-> v, r1 |-> {}, todo |-> Harts,
                    wait |-> {}, k |-> k]]

GOnly == UNCHANGED <<state, nthread, share, slots, ctx, hsm, rec, mem,
                     sentMeta, dead, lastStop, snap>>

\* During the scan, todo is the unread part of the mask and r1 accumulates
\* the sampled bits. Each hart is sampled once, in an arbitrary order.
GSample(h, x) ==
    /\ op[h] = "gmask" /\ x \in gs[h].todo
    /\ gs' = [gs EXCEPT ![h].todo = @ \ {x},
                        ![h].r1 = IF InMask(x) THEN @ \cup {x} ELSE @]
    /\ GOnly /\ UNCHANGED <<op, entry>>

GMaskDone(h) ==
    /\ op[h] = "gmask" /\ gs[h].todo = {}
    /\ op' = [op EXCEPT ![h] = "gset"]
    /\ gs' = [gs EXCEPT ![h].todo =
                    IF ~Resending THEN {}
                    ELSE IF Resend = "mask" THEN Harts \ (gs[h].r1 \cup {h})
                    ELSE Harts \ {h}]
    /\ GOnly /\ UNCHANGED entry

\* The round: hart x of the mask applies the update.  A hart that left the
\* mask meanwhile (stopped) does not; it reads the record when it restarts.
GDeliver(h, x) ==
    /\ op[h] = "gset" /\ x \in gs[h].r1
    /\ ~InMask(x) \/ CanTake(x)
    /\ entry' = IF InMask(x) THEN [entry EXCEPT ![gs[h].e][x] = gs[h].v] ELSE entry
    /\ gs'    = [gs EXCEPT ![h].r1 = @ \ {x}]
    /\ GOnly /\ UNCHANGED op

\* The re-send loop looks at hart x: wait for it, or skip it.
GLook(h, x) ==
    /\ op[h] = "gset" /\ gs[h].r1 = {} /\ x \in gs[h].todo
    /\ gs' = [gs EXCEPT ![h].todo = @ \ {x},
                        ![h].wait = IF Resend = "mask" \/ Pending(x)
                                    THEN @ \cup {x} ELSE @]
    /\ GOnly /\ UNCHANGED <<op, entry>>

\* Hart x is no longer START_PENDING: send to it ("state": if STARTED;
\* "mask": sbi_tlb_request skips a hart that is not interruptible).
GSend(h, x) ==
    /\ op[h] = "gset" /\ x \in gs[h].wait /\ ~Pending(x)
    /\ LET target == IF Resend = "state" THEN hsm[x] \in {"STARTED", "STARTING"}
                      ELSE InMask(x) IN
       /\ ~target \/ CanTake(x)
       /\ entry' = IF target THEN [entry EXCEPT ![gs[h].e][x] = gs[h].v] ELSE entry
    /\ gs' = [gs EXCEPT ![h].wait = @ \ {x}]
    /\ GOnly /\ UNCHANGED op

GDone(h) ==
    /\ op[h] = "gset"
    /\ gs[h].r1 = {} /\ gs[h].todo = {} /\ gs[h].wait = {}
    /\ op' = [op EXCEPT ![h] = gs[h].k]
    /\ gs' = [gs EXCEPT ![h] = NoG]
    /\ GOnly /\ UNCHANGED entry

TypeOK ==
    /\ state    \in [EIDs -> State]
    /\ nthread  \in [EIDs -> {0, 1}]
    /\ share    \in [EIDs -> ShareV]
    /\ slots    \in [EIDs -> [Slot -> SlotValues]]
    /\ ctx      \in [Harts -> Ctx]
    /\ op       \in [Harts -> Op]
    /\ hsm      \in [Harts -> HsmState]
    /\ rec      \in [EIDs -> EntryV]
    /\ gs       \in [Harts -> GSet \cup {NoG}]
    /\ entry    \in [EIDs -> [Harts -> EntryV]]
    /\ mem      \in [EIDs -> Data]
    /\ sentMeta \in [EIDs -> Prov]
    /\ dead     \in [EIDs -> BOOLEAN]
    /\ lastStop \in [EIDs -> StopKind]
    /\ snap     \in [EIDs -> Data]

Init ==
    /\ state    = [e \in EIDs |-> "INVALID"]
    /\ nthread  = [e \in EIDs |-> 0]
    /\ share    = [e \in EIDs |-> "NONE"]
    /\ slots    = [e \in EIDs |-> NoSlots]
    /\ ctx      = [h \in Harts |-> Host]
    /\ op       = [h \in Harts |-> "none"]
    /\ hsm      = [h \in Harts |-> "STARTED"]
    /\ entry    = [e \in EIDs |-> [h \in Harts |-> "UNSET"]]
    /\ rec      = [e \in EIDs |-> "UNSET"]
    /\ gs       = [h \in Harts |-> NoG]
    /\ mem      = [e \in EIDs |-> Zero]
    /\ sentMeta = [e \in EIDs |-> <<>>]
    /\ dead     = [e \in EIDs |-> FALSE]
    /\ lastStop = [e \in EIDs |-> "none"]
    /\ snap     = [e \in EIDs |-> Zero]

HostReady(h) == ctx[h] = Host /\ op[h] = "none" /\ hsm[h] = "STARTED"

\* A stop has released the lock but not yet updated the PMP (#13).
Stopping(e) == \E h \in Harts : ctx[h] = Sm(e) /\ OpK(h) \in {"stop_switch", "stop_done"}

-----------------------------------------------------------------------------
(* create_enclave: the regions are created and pmp_set_global(adm_region,  *)
(* PMP_NO_PERM) is called while the enclave is ALLOCATED; it is FRESH once *)
(* the call has returned. m0 supplies the initial metadata slots.          *)

Create(h, e, d, m0) ==
    /\ HostReady(h)
    /\ state[e] = "INVALID"
    /\ state'    = [state EXCEPT ![e] = "ALLOCATED"]
    /\ nthread'  = [nthread EXCEPT ![e] = 0]
    /\ share'    = [share EXCEPT ![e] = "RW"]
    /\ slots'    = [slots EXCEPT ![e] = m0]
    /\ ctx'      = [ctx EXCEPT ![h] = Sm(e)]
    \* a new region: no hart has an entry for it yet
    /\ GBegin(h, e, "NONE", "create_done", [x \in Harts |-> "UNSET"])
    /\ mem'      = [mem EXCEPT ![e] = d]
    /\ sentMeta' = [sentMeta EXCEPT ![e] = m0]
    /\ dead'     = [dead EXCEPT ![e] = FALSE]
    /\ lastStop' = [lastStop EXCEPT ![e] = "none"]
    /\ UNCHANGED <<hsm, snap>>

CreateDone(h, e) ==
    /\ ctx[h] = Sm(e) /\ op[h] = "create_done"
    /\ state' = [state EXCEPT ![e] = "FRESH"]
    /\ ctx'   = [ctx EXCEPT ![h] = Host]
    /\ op'    = [op EXCEPT ![h] = "none"]
    /\ UNCHANGED <<nthread, share, slots, hsm, entry, rec, gs, mem,
                   sentMeta, dead, lastStop, snap>>

\* platform_create_enclave or validate_and_hash_enclave fails after the
\* pmp_set_global: clear_enclave_metadata, then pmp_unset_global(adm_region)
\* (the region goes back to the host, as in DestroyUnset).  The SM has not
\* zeroed the ADM: its contents are what the host loaded.
CreateFail(h, e) ==
    /\ ctx[h] = Sm(e) /\ op[h] = "create_done"
    /\ share'    = [share EXCEPT ![e] = "NONE"]
    /\ slots'    = [slots EXCEPT ![e] = NoSlots]
    /\ GBegin(h, e, "UNSET", "c_free", entry[e])
    /\ UNCHANGED <<state, nthread, ctx, hsm, mem, sentMeta, dead, lastStop, snap>>

\* pmp_region_free_atomic and encl_free_eid.
CreateFree(h, e) ==
    /\ ctx[h] = Sm(e) /\ op[h] = "c_free"
    /\ state'    = [state EXCEPT ![e] = "INVALID"]
    /\ ctx'      = [ctx EXCEPT ![h] = Host]
    /\ op'       = [op EXCEPT ![h] = "none"]
    /\ sentMeta' = [sentMeta EXCEPT ![e] = <<>>]
    /\ UNCHANGED <<nthread, share, slots, hsm, entry, rec, gs, mem,
                   dead, lastStop, snap>>

-----------------------------------------------------------------------------
(* run_enclave / resume_enclave                                            *)

\* context_switch_to_enclave: the ADM entry is set to RW on this hart only.
Enter(h, e) ==
    /\ entry' = [entry EXCEPT ![e][h] = "RW"]
    /\ ctx'   = [ctx EXCEPT ![h] = Enc(e)]
    /\ op'    = [op EXCEPT ![h] = "none"]

\* Validation failure: return an error to the host (as implemented), or
\* start destroying the enclave on this hart (FixValidateFail).
Fail(h, e) ==
    /\ dead' = [dead EXCEPT ![e] = TRUE]
    /\ IF FixValidateFail
       THEN /\ state' = [state EXCEPT ![e] = "DESTROYING"]
            /\ op'    = [op EXCEPT ![h] = "d_zero"]
            /\ UNCHANGED ctx
       ELSE /\ ctx' = [ctx EXCEPT ![h] = Host]
            /\ op'  = [op EXCEPT ![h] = "none"]
            /\ UNCHANGED state

\* Successful validation: share := NONE and type_info cleared.
Accept(e) ==
    /\ share' = [share EXCEPT ![e] = "NONE"]
    /\ slots' = [slots EXCEPT ![e] = NoSlots]

RunBegin(h, e) ==
    /\ HostReady(h)
    /\ state[e] = "FRESH"
    /\ state'   = [state EXCEPT ![e] = "RUNNING"]
    /\ nthread' = [nthread EXCEPT ![e] = 1]
    /\ ctx'     = [ctx EXCEPT ![h] = Sm(e)]
    /\ op'      = [op EXCEPT ![h] = "run"]
    /\ UNCHANGED <<share, slots, hsm, entry, mem, sentMeta,
                   dead, lastStop, snap>>

RunValidate(h, e) ==
    /\ ctx[h] = Sm(e) /\ op[h] = "run"
    /\ IF share[e] = "RW"
       THEN IF Valid(e)
            THEN /\ Accept(e) /\ Enter(h, e)
                 /\ UNCHANGED <<state, dead>>
            ELSE /\ Fail(h, e)
                 /\ UNCHANGED <<share, slots, entry>>
       ELSE \* "share state must be ADM_SHARE_RW before running"
            /\ ctx' = [ctx EXCEPT ![h] = Host]
            /\ op'  = [op EXCEPT ![h] = "none"]
            /\ UNCHANGED <<state, share, slots, entry, dead>>
    /\ UNCHANGED <<nthread, hsm, mem, sentMeta, lastStop, snap>>

ResumeBegin(h, e) ==
    /\ HostReady(h)
    /\ state[e] \in {"RUNNING", "STOPPED"}
    /\ nthread[e] = 0
    /\ ~(FixStopping /\ Stopping(e))
    /\ state'   = [state EXCEPT ![e] = "RUNNING"]
    /\ nthread' = [nthread EXCEPT ![e] = 1]
    /\ ctx'     = [ctx EXCEPT ![h] = Sm(e)]
    /\ op'      = [op EXCEPT ![h] = "resume_revoke"]
    /\ UNCHANGED <<share, slots, hsm, entry, mem, sentMeta,
                   dead, lastStop, snap>>

\* "restore default permission": pmp_set_global(rid, PMP_NO_PERM) when
\* shared; nothing when share is NONE ("assume another harts have no
\* permission").
ResumeRevoke(h, e) ==
    /\ ctx[h] = Sm(e) /\ op[h] = "resume_revoke"
    /\ IF share[e] \in {"RW", "RONLY"}
       THEN GBegin(h, e, "NONE", "resume_validate", entry[e])
       ELSE /\ op' = [op EXCEPT ![h] = "resume_validate"]
            /\ UNCHANGED <<entry, rec, gs>>
    /\ UNCHANGED <<state, nthread, share, slots, ctx, hsm, mem,
                   sentMeta, dead, lastStop, snap>>

ResumeValidate(h, e) ==
    /\ ctx[h] = Sm(e) /\ op[h] = "resume_validate"
    /\ CASE share[e] = "RW" ->
              IF Valid(e)
              THEN /\ Accept(e)
                   /\ Enter(h, e)
                   /\ UNCHANGED <<state, dead>>
              ELSE /\ Fail(h, e)
                   /\ UNCHANGED <<share, slots, entry>>
         [] share[e] = "RONLY" ->
              /\ share' = [share EXCEPT ![e] = "NONE"]
              /\ slots' = IF FixStaleMeta THEN [slots EXCEPT ![e] = NoSlots]
                          ELSE slots
              /\ Enter(h, e)
              /\ UNCHANGED <<state, dead>>
         [] OTHER ->
              /\ Enter(h, e)
              /\ UNCHANGED <<state, share, slots, dead>>
    /\ UNCHANGED <<nthread, hsm, mem, sentMeta, lastStop, snap>>

-----------------------------------------------------------------------------
(* Stops, issued by the enclave on hart h (caller: enclave context).       *)

\* Ghost updates of a stop that reaches the host with sharing state s.
StopGhosts(e, s, kind) ==
    /\ lastStop' = [lastStop EXCEPT ![e] = kind]
    /\ snap'     = [snap EXCEPT ![e] = mem[e]]

\* n_thread-- and STOPPED when it reaches zero (only when stoppable).
Dec(e) ==
    /\ nthread' = [nthread EXCEPT ![e] = nthread[e] - 1]
    /\ state'   = IF nthread[e] - 1 = 0 THEN [state EXCEPT ![e] = "STOPPED"]
                  ELSE state

\* The lock is dropped; context_switch_to_host follows (StopSwitch).
ToSwitch(h, e) ==
    /\ ctx' = [ctx EXCEPT ![h] = Sm(e)]
    /\ op'  = [op EXCEPT ![h] = "stop_switch"]

\* stop_enclave (timer interrupt, edge call without sharing):
\* share := NONE even when not stoppable.
StopInvoluntary(h, e) ==
    /\ ctx[h] = Enc(e)
    /\ share' = [share EXCEPT ![e] = "NONE"]
    /\ IF state[e] = "RUNNING"
       THEN /\ Dec(e)
            /\ ToSwitch(h, e)
            /\ StopGhosts(e, "NONE", "invol")
       ELSE UNCHANGED <<state, nthread, ctx, op, lastStop, snap>>
    /\ UNCHANGED <<slots, hsm, entry, rec, mem, sentMeta, dead>>

\* exit_enclave: the share state is left as it is.
Exit(h, e) ==
    /\ ctx[h] = Enc(e)
    /\ state[e] = "RUNNING"
    /\ Dec(e)
    /\ ToSwitch(h, e)
    /\ StopGhosts(e, share[e], "exit")
    /\ UNCHANGED <<share, slots, hsm, entry, rec, mem, sentMeta, dead>>

\* context_switch_to_host, run after the lock is released: it reads the
\* sharing state as it is now (#13), and maps an out-of-range value to NONE.
\* A shared ADM is granted on every hart (pmp_set_global) before the hart
\* returns to the host (StopDone).
StopSwitch(h, e) ==
    /\ ctx[h] = Sm(e) /\ op[h] = "stop_switch"
    /\ share' = IF share[e] = "BAD" THEN [share EXCEPT ![e] = "NONE"] ELSE share
    /\ CASE share[e] = "RW"    -> GBegin(h, e, "RW", "stop_done", entry[e]) /\ UNCHANGED ctx
         [] share[e] = "RONLY" -> GBegin(h, e, "R", "stop_done", entry[e]) /\ UNCHANGED ctx
         [] OTHER ->
              /\ entry' = [entry EXCEPT ![e][h] = "NONE"]
              /\ ctx'   = [ctx EXCEPT ![h] = Host]
              /\ op'    = [op EXCEPT ![h] = "none"]
              /\ UNCHANGED <<rec, gs>>
    /\ UNCHANGED <<state, nthread, slots, hsm, mem, sentMeta,
                   dead, lastStop, snap>>

StopDone(h, e) ==
    /\ ctx[h] = Sm(e) /\ op[h] = "stop_done"
    /\ ctx' = [ctx EXCEPT ![h] = Host]
    /\ op'  = [op EXCEPT ![h] = "none"]
    /\ UNCHANGED <<state, nthread, share, slots, hsm, entry, rec, gs, mem,
                   sentMeta, dead, lastStop, snap>>

Kind(s) == CASE s = "RONLY" -> "share_ro"
             [] s = "RW"    -> "share_rw"
             [] OTHER       -> "share_none"

\* stop_enclave_with_share(type_info = (isNull ? NULL : p), count = |p|,
\* share_type = s).
StopShare(h, e, s, isNull, p) ==
    LET stoppable == state[e] = "RUNNING"
        nullRW    == isNull /\ s = "RW"
        sl        == Overwrite(slots[e], IF isNull THEN <<>> ELSE p)
    IN
    /\ ctx[h] = Enc(e)
    \* With the fixes, these calls are rejected before anything changes.
    /\ ~(FixShareType /\ s = "BAD")
    /\ ~(FixNullRW /\ (nullRW \/ ~stoppable))
    /\ CASE nullRW ->
              \* n_thread / state already updated; share := NONE; return
              \* ILLEGAL_ARGUMENT to the enclave, which keeps running.
              /\ IF stoppable THEN Dec(e) ELSE UNCHANGED <<state, nthread>>
              /\ share' = [share EXCEPT ![e] = "NONE"]
              /\ UNCHANGED <<slots, ctx, op, entry, sentMeta,
                             lastStop, snap>>
         [] ~stoppable ->
              \* share and type_info updated, NOT_RUNNING returned.
              /\ share' = [share EXCEPT ![e] = s]
              /\ slots' = [slots EXCEPT ![e] = sl]
              /\ UNCHANGED <<state, nthread, ctx, op, entry,
                             sentMeta, lastStop, snap>>
         [] OTHER ->
              /\ Dec(e)
              /\ slots'    = [slots EXCEPT ![e] = sl]
              /\ share'    = [share EXCEPT ![e] = s]
              /\ ToSwitch(h, e)
              /\ StopGhosts(e, s, Kind(s))
              /\ sentMeta' = IF s = "RW" THEN [sentMeta EXCEPT ![e] = p]
                             ELSE sentMeta
              /\ UNCHANGED entry
    /\ UNCHANGED <<hsm, mem, dead>>

-----------------------------------------------------------------------------
(* destroy_enclave                                                         *)

DestroyBegin(h, e) ==
    /\ HostReady(h)
    \* ENCLAVE_EXISTS(eid) && state <= STOPPED
    /\ state[e] \in (IF FixDestroyGuard THEN {"FRESH", "STOPPED"}
                     ELSE {"DESTROYING", "ALLOCATED", "FRESH", "STOPPED"})
    /\ ~(FixStopping /\ Stopping(e))
    /\ state' = [state EXCEPT ![e] = "DESTROYING"]
    /\ ctx'   = [ctx EXCEPT ![h] = Sm(e)]
    /\ op'    = [op EXCEPT ![h] = "d_zero"]
    /\ UNCHANGED <<nthread, share, slots, hsm, entry, mem,
                   sentMeta, dead, lastStop, snap>>

\* 1.a clear all pages
DestroyZero(h, e) ==
    /\ ctx[h] = Sm(e) /\ op[h] = "d_zero"
    /\ mem'    = [mem EXCEPT ![e] = Zero]
    /\ op'     = [op EXCEPT ![h] = "d_unset"]
    /\ UNCHANGED <<state, nthread, share, slots, ctx, hsm, entry,
                   sentMeta, dead, lastStop, snap>>

\* 1.b pmp_unset_global + pmp_region_free_atomic: the region goes back to
\* the host.
DestroyUnset(h, e) ==
    /\ ctx[h] = Sm(e) /\ op[h] = "d_unset"
    /\ GBegin(h, e, "UNSET", "d_reset", entry[e])
    /\ UNCHANGED <<state, nthread, share, slots, ctx, hsm, mem,
                   sentMeta, dead, lastStop, snap>>

\* 2-3. reset the metadata and encl_free_eid (state := INVALID).
DestroyReset(h, e) ==
    /\ ctx[h] = Sm(e) /\ op[h] = "d_reset"
    /\ state'    = [state EXCEPT ![e] = "INVALID"]
    /\ nthread'  = [nthread EXCEPT ![e] = 0]
    /\ share'    = [share EXCEPT ![e] = "NONE"]
    /\ slots'    = [slots EXCEPT ![e] = NoSlots]
    /\ ctx'      = [ctx EXCEPT ![h] = Host]
    /\ op'       = [op EXCEPT ![h] = "none"]
    /\ sentMeta' = [sentMeta EXCEPT ![e] = <<>>]
    /\ lastStop' = [lastStop EXCEPT ![e] = "none"]
    /\ UNCHANGED <<hsm, entry, mem, dead, snap>>

-----------------------------------------------------------------------------
(* HSM.  hart_stop and hart_suspend are issued by the host on the hart     *)
(* itself; hart_start by any started host hart.  The SM refuses HSM calls  *)
(* from an enclave (sbi_trap_hack.c).  A restarted hart goes               *)
(* through OpenSBI warm boot (init_warm_startup -> final_init ->           *)
(* sm_init(false) -> pmp_init), which programs only the SM and OS regions; *)
(* a hart woken from non-retentive suspend goes through init_warm_resume,  *)
(* whose sbi_hart_pmp_configure puts the root domain's "all memory" region *)
(* above every SM entry and never calls final_init.                        *)

\* Entries programmed from the records (#7 fix).
Restored(h) == [e \in EIDs |-> [entry[e] EXCEPT ![h] = rec[e]]]
Cleared(h)  == [e \in EIDs |-> [entry[e] EXCEPT ![h] = "UNSET"]]

HsmOnly(h, st) ==
    /\ hsm' = [hsm EXCEPT ![h] = st]
    /\ UNCHANGED <<state, nthread, share, slots, ctx, op, rec, gs, mem,
                   sentMeta, dead, lastStop, snap>>

HartStop(h) ==
    /\ HostReady(h)
    /\ Cardinality(Started) > 1
    /\ HsmOnly(h, "STOPPED") /\ UNCHANGED entry

\* hart_start: init_warm_startup (domain PMP, then sm_init -> pmp_init).
HartStart(h) ==
    /\ hsm[h] = "STOPPED"
    /\ \E h2 \in Harts : HostReady(h2)
    /\ HsmOnly(h, "PENDING") /\ entry' = Cleared(h)

\* final_init -> sm_init(false), still START_PENDING.
HartInit(h) ==
    /\ hsm[h] = "PENDING"
    /\ HsmOnly(h, "PENDING_R")
    /\ entry' = IF FixHartRestart /\ RestoreAt \in {"init", "init_resend"}
                THEN Restored(h) ELSE entry

\* sbi_hsm_prepare_next_jump: START_PENDING -> STARTED.
HartStarted(h) ==
    /\ hsm[h] = "PENDING_R"
    /\ HsmOnly(h, "STARTING") /\ UNCHANGED entry

HartSuspend(h) ==
    /\ HostReady(h)
    /\ Cardinality(Started) > 1
    /\ HsmOnly(h, "SUSPENDED") /\ UNCHANGED entry

\* Retentive suspend: PMP kept.
HartWakeRet(h) ==
    /\ hsm[h] = "SUSPENDED"
    /\ HsmOnly(h, "STARTED") /\ UNCHANGED entry

\* Non-retentive suspend: init_warm_resume -> sbi_hart_pmp_configure puts
\* the root domain's "all memory" region above every SM entry.  The SM's
\* HSM device (FixNonRetSuspend) refuses such a suspend with an error other
\* than SBI_ENOTSUPP, so OpenSBI does not fall back to its default.
HartWakeNonRet(h) ==
    /\ ~FixNonRetSuspend
    /\ hsm[h] = "SUSPENDED"
    /\ HsmOnly(h, "RESUMING") /\ entry' = Cleared(h)

\* sbi_hsm_hart_resume_finish: -> STARTED.
HartResumed(h) ==
    /\ hsm[h] = "RESUMING"
    /\ HsmOnly(h, "STARTING") /\ UNCHANGED entry

\* Last M-mode step before sbi_hart_switch_mode (a hook here is the
\* "started" variant of the fix).
HartEnterS(h) ==
    /\ hsm[h] = "STARTING"
    /\ HsmOnly(h, "STARTED")
    /\ entry' = IF FixHartRestart /\ RestoreAt = "started"
                THEN Restored(h) ELSE entry

-----------------------------------------------------------------------------
(* Memory accesses                                                         *)

Adversarial(h, e) ==
    /\ hsm[h] = "STARTED"
    /\ \/ ctx[h] = Host
       \/ \E e2 \in EIDs \ {e} : ctx[h] = Enc(e2)

EncWrite(h, e, d) ==
    /\ ctx[h] = Enc(e)
    /\ Eff(e, h) = "RW"
    /\ mem'    = [mem EXCEPT ![e] = d]
    /\ UNCHANGED <<state, nthread, share, slots, ctx, op, hsm, entry,
                   sentMeta, dead, lastStop, snap>>

AdvWrite(h, e, d) ==
    /\ Adversarial(h, e)
    /\ state[e] # "INVALID"
    /\ Eff(e, h) = "RW"
    /\ mem'    = [mem EXCEPT ![e] = d]
    /\ UNCHANGED <<state, nthread, share, slots, ctx, op, hsm, entry,
                   sentMeta, dead, lastStop, snap>>

-----------------------------------------------------------------------------

Next ==
    \/ \E h \in Harts, e \in EIDs :
        \/ \E d \in Data, m0 \in [Slot -> SlotValues] : Create(h, e, d, m0)
        \/ CreateDone(h, e) \/ CreateFail(h, e) \/ CreateFree(h, e)
        \/ (RunBegin(h, e) \/ RunValidate(h, e)) /\ UNCHANGED <<rec, gs>>
        \/ (ResumeBegin(h, e) \/ ResumeValidate(h, e)) /\ UNCHANGED <<rec, gs>>
        \/ ResumeRevoke(h, e)
        \/ (StopInvoluntary(h, e) \/ Exit(h, e)) /\ UNCHANGED gs
        \/ StopSwitch(h, e) \/ StopDone(h, e)
        \/ \E s \in ShareV : (\/ StopShare(h, e, s, TRUE, <<>>)
                              \/ \E p \in Prov : StopShare(h, e, s, FALSE, p))
                             /\ UNCHANGED <<rec, gs>>
        \/ (DestroyBegin(h, e) \/ DestroyZero(h, e) \/ DestroyReset(h, e))
              /\ UNCHANGED <<rec, gs>>
        \/ DestroyUnset(h, e)
        \/ (\E d \in Data : EncWrite(h, e, d) \/ AdvWrite(h, e, d))
              /\ UNCHANGED <<rec, gs>>
    \/ \E h, x \in Harts : GSample(h, x) \/ GDeliver(h, x) \/ GLook(h, x) \/ GSend(h, x)
    \/ \E h \in Harts :
        \/ GMaskDone(h) \/ GDone(h)
        \/ HartStop(h) \/ HartStart(h) \/ HartInit(h) \/ HartStarted(h)
        \/ HartSuspend(h) \/ HartWakeRet(h) \/ HartWakeNonRet(h)
        \/ HartResumed(h) \/ HartEnterS(h)

Spec == Init /\ [][Next]_vars

-----------------------------------------------------------------------------
(* Properties of MODEL.typ Section 7, restated on the implementation       *)
(* variables. Eff(e, h) is the effective permission; Entering filters     *)
(* SM operations to run and resume.                                        *)

\* The enclave holds its ADM region: from creation until a destroyer
\* unsets the entry (the two last destroy steps correspond to the atomic
\* DestroyFree of ADM.tla), or a failed create unsets it.
Released(e) == \E h \in Harts : ctx[h] = Sm(e) /\ OpK(h) \in {"d_reset", "c_free"}
Exists(e) == state[e] # "INVALID" /\ ~Released(e)
Validating(h, e) == ctx[h] = Sm(e) /\ op[h] \in {"run", "resume_validate"}
Entering(h, e) == ctx[h] = Sm(e) /\ OpK(h) \in {"run", "resume_revoke", "resume_validate"}
\* A destroyer has zeroed the contents and has not yet unset the entry
\* (once it is unset, the region belongs to the host again).
Zeroed(e) == \E h \in Harts : ctx[h] = Sm(e) /\ OpK(h) = "d_unset"
KeepKinds == {"share_none", "share_ro", "invol", "exit"}

(* Intermediate properties (Section 7.3) *)

L1_RunnerConsistent ==
    \A e \in EIDs :
        LET runners == {h \in Harts : ctx[h] = Enc(e) \/ Entering(h, e)} IN
        /\ Cardinality(runners) <= 1
        /\ (runners # {} => (state[e] = "RUNNING" /\ nthread[e] = 1))

L2_InitialProtection ==
    \A e \in EIDs : state[e] = "FRESH" => \A h \in Harts : Eff(e, h) = "NONE"

L3_NoAccessDuringValidation ==
    \A e \in EIDs, h \in Harts :
        Validating(h, e) => \A h2 \in Harts : Eff(e, h2) = "NONE"

L4_ExclusiveWhileRunning ==
    \A e \in EIDs, h \in Harts :
        ctx[h] = Enc(e) =>
            /\ Eff(e, h) = "RW"
            /\ \A h2 \in Harts \ {h} : Eff(e, h2) = "NONE"

L5_OnlyExplicitGrant ==
    \A e \in EIDs, h \in Harts :
        (ctx[h] # Enc(e) /\ Exists(e)) => PermLeq(Eff(e, h), HostPerm(share[e]))

L6_NoGrantWithoutShare ==
    \A e \in EIDs :
        (state[e] = "STOPPED" /\ lastStop[e] \in {"invol", "exit"}) =>
            /\ HostPerm(share[e]) = "NONE"
            /\ \A h \in Harts : Eff(e, h) = "NONE"

L7_ZeroedBeforeRelease ==
    \A e \in EIDs : (Zeroed(e) /\ HostPerm(share[e]) # "RW") => mem[e] = Zero

L8_PendingValidation ==
    \A e \in EIDs :
        (/\ state[e] \in {"FRESH", "STOPPED"} \/ \E h \in Harts : Entering(h, e)
         /\ lastStop[e] \notin KeepKinds) => share[e] = "RW"

L9_FreshMetadata ==
    \A e \in EIDs :
        (Exists(e) /\ share[e] = "RW") => slots[e] = Padded(sentMeta[e])

L10_ContentsPreserved ==
    \A e \in EIDs :
        (/\ state[e] \in {"STOPPED", "RUNNING"}
         /\ lastStop[e] \in KeepKinds
         /\ \A h \in Harts : ctx[h] # Enc(e)) => mem[e] = snap[e]

(* Final properties (Section 7.4) *)

E1_Confidentiality ==
    \A e \in EIDs, h \in Harts :
        /\ (ctx[h] # Enc(e) /\ Exists(e)) => PermLeq(Eff(e, h), HostPerm(share[e]))
        /\ ctx[h] = Enc(e) => \A h2 \in Harts \ {h} : Eff(e, h2) = "NONE"
        /\ (state[e] = "STOPPED" /\ lastStop[e] \in {"invol", "exit"}) =>
               (HostPerm(share[e]) = "NONE" /\ Eff(e, h) = "NONE")
        /\ (Zeroed(e) /\ HostPerm(share[e]) # "RW") => mem[e] = Zero

E1_RevokedBeforeEnter ==
    [][\A e \in EIDs, h \in Harts :
          (ctx[h] # Enc(e) /\ ctx'[h] = Enc(e)) =>
              \A h2 \in Harts : Eff(e, h2) = "NONE"]_vars

E2_Integrity ==
    [][\A e \in EIDs, h \in Harts :
          (ctx[h] # Enc(e) /\ ctx'[h] = Enc(e)) =>
              /\ mem'[e] = mem[e]
              /\ IF lastStop[e] \in KeepKinds THEN mem[e] = snap[e]
                                            ELSE WF(mem[e], sentMeta[e])]_vars

(* Other properties (Section 7.5) *)

X2_IsolatedWhenNotShared ==
    \A e \in EIDs, h \in Harts :
        (Exists(e) /\ HostPerm(share[e]) = "NONE" /\ Eff(e, h) # "NONE")
            => ctx[h] = Enc(e)

\* Safety after failed validation: destruction has begun or finished.
X3_FailClosed ==
    \A e \in EIDs :
        dead[e] =>
            /\ state[e] \in {"DESTROYING", "INVALID"}
            /\ \A h \in Harts : ctx[h] # Enc(e)

\* Weaker form: it never executes again.
X3_NeverRunsAgain ==
    \A e \in EIDs : dead[e] => \A h \in Harts : ctx[h] # Enc(e)

\* At most one hart destroys a given enclave.
X4_SingleDestroyer ==
    \A e \in EIDs :
        Cardinality({h \in Harts : ctx[h] = Sm(e) /\ OpK(h) \in {"d_zero", "d_unset", "d_reset"}}) <= 1

-----------------------------------------------------------------------------
(* Reachability witnesses (expected to be VIOLATED in every configuration) *)

Reach_ResumedAfterRWShare ==
    ~ \E e \in EIDs, h \in Harts : ctx[h] = Enc(e) /\ lastStop[e] = "share_rw"

Reach_RunsWhileHartStopped ==
    ~ \E e \in EIDs, h, h2 \in Harts : ctx[h] = Enc(e) /\ hsm[h2] = "STOPPED"

Reach_ValidationFails ==
    ~ \E e \in EIDs : dead[e]

\* Observe the validation transition itself: later writes in ENC and
\* zeroing in DESTROYING must not count as the contents at validation.
Enters(h, e) == Validating(h, e) /\ ctx'[h] = Enc(e)
Rejects(h, e) == Validating(h, e) /\ ~dead[e] /\ dead'[e]

Reach_EmptyInitialEntry ==
    [][~(\E h \in Harts, e \in EIDs :
        Enters(h, e) /\ op[h] = "run" /\ Active(sentMeta[e]) = {}
        /\ mem[e].headerOK /\ mem[e].regions = {})]_vars

Reach_EmptyRWResume ==
    [][~(\E h \in Harts, e \in EIDs :
        Enters(h, e) /\ lastStop[e] = "share_rw" /\ sentMeta[e] = <<>>
        /\ mem[e].headerOK /\ mem[e].regions = {})]_vars

Reach_ZeroRejectedWithEmptyMeta ==
    [][~(\E h \in Harts, e \in EIDs :
        Rejects(h, e) /\ Active(sentMeta[e]) = {} /\ mem[e] = Zero)]_vars

Reach_TwoRegionsAccepted ==
    [][~(\E h \in Harts, e \in EIDs :
        Enters(h, e) /\ lastStop[e] = "share_rw"
        /\ Cardinality(mem[e].regions) = 2 /\ WF(mem[e], sentMeta[e]))]_vars

Reach_PartialMatchRejected ==
    [][~(\E h \in Harts, e \in EIDs :
        LET expected == Descriptors(sentMeta[e]) IN
        /\ Rejects(h, e) /\ lastStop[e] = "share_rw" /\ mem[e].headerOK
        /\ Cardinality(RegionUIDs(expected)) = 2
        /\ RegionUIDs(mem[e].regions) = RegionUIDs(expected)
        /\ Cardinality(mem[e].regions \cap expected) = 1)]_vars

Reach_DuplicateUIDRejected ==
    [][~(\E h \in Harts, e \in EIDs :
        /\ Rejects(h, e) /\ mem[e].headerOK
        /\ Cardinality(Active(sentMeta[e])) = 2
        /\ Descriptors(sentMeta[e]) = mem[e].regions
        /\ Cardinality(mem[e].regions) = 1)]_vars

Reach_ShapeMismatchRejected ==
    [][~(\E h \in Harts, e \in EIDs :
        LET expected == Descriptors(sentMeta[e]) IN
        /\ Rejects(h, e) /\ mem[e].headerOK
        /\ Cardinality(Active(sentMeta[e])) = 1
        /\ RegionUIDs(mem[e].regions) = RegionUIDs(expected)
        /\ mem[e].regions # expected)]_vars

Reach_ReadOnlyResume ==
    [][~(\E h \in Harts, e \in EIDs :
        Enters(h, e) /\ lastStop[e] = "share_ro" /\ mem[e] = snap[e]
        /\ \A x \in Harts : Eff(e, x) = "NONE")]_vars

\* Same descriptors and a different payload after a writable share.
Reach_ChangedPayloadAccepted ==
    [][~(\E h \in Harts, e \in EIDs :
        Enters(h, e) /\ lastStop[e] = "share_rw" /\ WF(mem[e], sentMeta[e])
        /\ snap[e].headerOK /\ snap[e].regions = mem[e].regions /\ mem[e].regions # {}
        /\ snap[e].payload # mem[e].payload)]_vars

\* A hart is restarting while the ADM is shared with the host.
Reach_RestartWhileShared ==
    ~ \E e \in EIDs, h \in Harts : hsm[h] = "PENDING_R" /\ rec[e] = "RW"

\* A hart is in context_switch_to_host after the lock was dropped.
Reach_StopSwitchPending ==
    ~ \E h \in Harts : op[h] = "stop_switch"

\* A pmp_set_global waits for a restarting hart, with a revocation to send.
Reach_ResendWaits ==
    ~ \E h \in Harts : op[h] = "gset" /\ gs[h].wait # {} /\ gs[h].v = "NONE"

\* A failed create has unset the ADM entry on every hart it reached.
Reach_CreateFails ==
    ~ \E h \in Harts : op[h] = "c_free"

=============================================================================
