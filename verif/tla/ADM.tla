-------------------------------- MODULE ADM --------------------------------
(***************************************************************************)
(* Design model of Additional Data Memory (ADM) / Protected Sharing.       *)
(*                                                                         *)
(* This module transcribes Sections 3-5 of verif/docs/MODEL.typ and        *)
(* states the final properties E1 (confidentiality) and E2 (integrity)     *)
(* with the intermediate properties L1-L10 they are derived from           *)
(* (Sections 7.3 and 7.4).                                                 *)
(*                                                                         *)
(* Abstractions made here, beyond those of MODEL.typ:                      *)
(*  - Region placement (K1, K2) is not modeled; an ADM exists exactly      *)
(*    while state[e] # "INVALID".                                          *)
(*  - The ADM contents are a single abstract value from Data, and the      *)
(*    structural predicate WF(mem, meta) is abstracted to "mem = meta".    *)
(*  - Reads are not modeled (they change no state); E1 is stated on the    *)
(*    permissions.                                                         *)
(*  - The execute permission is not in Perm.                               *)
(***************************************************************************)
EXTENDS Naturals, FiniteSets

CONSTANTS
    Harts,      \* set of harts
    EIDs,       \* set of enclave IDs
    Data,       \* abstract ADM contents
    Zero,       \* the all-zero contents
    Meta,       \* expected metadata values
    NoE,        \* "no enclave"
    NoH,        \* "no hart"
    NoMeta      \* "no metadata"

ASSUME /\ Zero \in Data
       /\ Meta \subseteq Data \ {Zero}
       /\ NoE \notin EIDs
       /\ NoH \notin Harts
       /\ NoMeta \notin Meta

VARIABLES
    state,      \* state[e]   : lifecycle state of enclave e
    share,      \* share[e]   : sharing state (permission granted to the host)
    meta,       \* meta[e]    : expected metadata for the next validation
    phase,      \* phase[e]   : SM-internal progress of run / resume / destroy
    runner,     \* runner[e]  : hart executing e, or processing run / resume
    ctx,        \* ctx[h]     : context of hart h
    pmp,        \* pmp[e][h]  : S/U-mode permission of hart h on e's ADM
    mem,        \* mem[e]     : contents of e's ADM
    \* ghost variables
    lastStop,   \* lastStop[e]: how e was stopped most recently
    sentMeta,   \* sentMeta[e]: metadata most recently supplied by a legitimate source
    snap        \* snap[e]    : contents of the ADM at the most recent stop

vars == <<state, share, meta, phase, runner, ctx, pmp, mem, lastStop,
         sentMeta, snap>>

Perm     == {"NONE", "R", "RW"}
Share    == {"NONE", "RONLY", "RW"}
State    == {"INVALID", "FRESH", "RUNNING", "STOPPED", "DESTROYING"}
Phase    == {"IDLE", "REVOKING", "VALIDATING", "ZEROED"}
StopKind == {"none", "share_none", "share_ro", "share_rw", "invol", "exit"}

Host   == <<"HOST", NoE>>
Enc(e) == <<"ENC", e>>
Sm(e)  == <<"SM", e>>
Ctx    == {Host} \cup {Enc(e) : e \in EIDs} \cup {Sm(e) : e \in EIDs}

PermRank(p) == CASE p = "NONE" -> 0
                 [] p = "R"    -> 1
                 [] p = "RW"   -> 2
PermLeq(p, q) == PermRank(p) <= PermRank(q)

HostPerm(s) == CASE s = "NONE"  -> "NONE"
                 [] s = "RONLY" -> "R"
                 [] s = "RW"    -> "RW"

\* Abstract structural predicate (MODEL.typ Section 6.2).
WF(d, m) == d = m

NoPerm == [h \in Harts |-> "NONE"]

TypeOK ==
    /\ state    \in [EIDs -> State]
    /\ share    \in [EIDs -> Share]
    /\ meta     \in [EIDs -> Meta \cup {NoMeta}]
    /\ phase    \in [EIDs -> Phase]
    /\ runner   \in [EIDs -> Harts \cup {NoH}]
    /\ ctx      \in [Harts -> Ctx]
    /\ pmp      \in [EIDs -> [Harts -> Perm]]
    /\ mem      \in [EIDs -> Data]
    /\ lastStop \in [EIDs -> StopKind]
    /\ sentMeta \in [EIDs -> Meta \cup {NoMeta}]
    /\ snap     \in [EIDs -> Data]

Init ==
    /\ state    = [e \in EIDs |-> "INVALID"]
    /\ share    = [e \in EIDs |-> "NONE"]
    /\ meta     = [e \in EIDs |-> NoMeta]
    /\ phase    = [e \in EIDs |-> "IDLE"]
    /\ runner   = [e \in EIDs |-> NoH]
    /\ ctx      = [h \in Harts |-> Host]
    /\ pmp      = [e \in EIDs |-> NoPerm]
    /\ mem      = [e \in EIDs |-> Zero]
    /\ lastStop = [e \in EIDs |-> "none"]
    /\ sentMeta = [e \in EIDs |-> NoMeta]
    /\ snap     = [e \in EIDs |-> Zero]

-----------------------------------------------------------------------------
(* SM operations (MODEL.typ Section 5.1)                                   *)

\* The host creates enclave e with initial ADM contents d and metadata m0.
Create(h, e, d, m0) ==
    /\ ctx[h] = Host
    /\ state[e] = "INVALID"
    /\ state'    = [state EXCEPT ![e] = "FRESH"]
    /\ share'    = [share EXCEPT ![e] = "RW"]
    /\ meta'     = [meta EXCEPT ![e] = m0]
    /\ pmp'      = [pmp EXCEPT ![e] = NoPerm]
    /\ mem'      = [mem EXCEPT ![e] = d]
    /\ lastStop' = [lastStop EXCEPT ![e] = "none"]
    \* The host initialized the ADM, so it must be validated before the first run.
    /\ sentMeta' = [sentMeta EXCEPT ![e] = m0]
    /\ UNCHANGED <<phase, runner, ctx, snap>>

RunBegin(h, e) ==
    /\ ctx[h] = Host
    /\ state[e] = "FRESH"
    /\ state'  = [state EXCEPT ![e] = "RUNNING"]
    /\ ctx'    = [ctx EXCEPT ![h] = Sm(e)]
    /\ runner' = [runner EXCEPT ![e] = h]
    /\ phase'  = [phase EXCEPT ![e] = "VALIDATING"]
    /\ UNCHANGED <<share, meta, pmp, mem, lastStop,
                   sentMeta, snap>>

ResumeBegin(h, e) ==
    /\ ctx[h] = Host
    /\ state[e] = "STOPPED"
    /\ phase[e] = "IDLE"
    /\ state'  = [state EXCEPT ![e] = "RUNNING"]
    /\ ctx'    = [ctx EXCEPT ![h] = Sm(e)]
    /\ runner' = [runner EXCEPT ![e] = h]
    /\ phase'  = [phase EXCEPT ![e] = "REVOKING"]
    /\ UNCHANGED <<share, meta, pmp, mem, lastStop,
                   sentMeta, snap>>

\* One hart applies the revocation requested through an IPI.
RevokeStep(h, e) ==
    /\ phase[e] = "REVOKING"
    /\ pmp[e][h] # "NONE"
    /\ pmp' = [pmp EXCEPT ![e][h] = "NONE"]
    /\ UNCHANGED <<state, share, meta, phase, runner, ctx, mem, lastStop,
                   sentMeta, snap>>

RevokeDone(e) ==
    /\ phase[e] = "REVOKING"
    /\ \A h \in Harts : pmp[e][h] = "NONE"
    /\ phase' = [phase EXCEPT ![e] = "VALIDATING"]
    /\ UNCHANGED <<state, share, meta, runner, ctx, pmp, mem, lastStop,
                   sentMeta, snap>>

\* Validation succeeds (or is not required); the enclave is entered.
ValidatePass(e) ==
    /\ phase[e] = "VALIDATING"
    /\ share[e] # "RW" \/ WF(mem[e], meta[e])
    /\ LET h == runner[e] IN
        /\ pmp' = [pmp EXCEPT ![e][h] = "RW"]
        /\ ctx' = [ctx EXCEPT ![h] = Enc(e)]
    /\ share' = [share EXCEPT ![e] = "NONE"]
    /\ meta'  = [meta EXCEPT ![e] = NoMeta]
    /\ phase' = [phase EXCEPT ![e] = "IDLE"]
    /\ UNCHANGED <<state, runner, mem, lastStop, sentMeta, snap>>

\* Validation fails; the SM starts destroying the enclave.
ValidateFail(e) ==
    /\ phase[e] = "VALIDATING"
    /\ share[e] = "RW"
    /\ ~WF(mem[e], meta[e])
    /\ ctx'    = [ctx EXCEPT ![runner[e]] = Host]
    /\ runner' = [runner EXCEPT ![e] = NoH]
    /\ phase'  = [phase EXCEPT ![e] = "IDLE"]
    /\ state'  = [state EXCEPT ![e] = "DESTROYING"]
    /\ UNCHANGED <<share, meta, pmp, mem, lastStop, sentMeta, snap>>

\* Enclave e, running on hart h, stops with sharing state s and metadata m.
Stop(h, e, s, m, kind) ==
    /\ ctx[h] = Enc(e)
    /\ state[e] = "RUNNING"
    /\ state'    = [state EXCEPT ![e] = "STOPPED"]
    /\ share'    = [share EXCEPT ![e] = s]
    /\ meta'     = [meta EXCEPT ![e] = m]
    /\ ctx'      = [ctx EXCEPT ![h] = Host]
    /\ runner'   = [runner EXCEPT ![e] = NoH]
    /\ pmp'      = IF s = "NONE"
                   THEN [pmp EXCEPT ![e][h] = "NONE"]
                   ELSE [pmp EXCEPT ![e] = [h2 \in Harts |-> HostPerm(s)]]
    /\ lastStop' = [lastStop EXCEPT ![e] = kind]
    \* Sharing discloses the current contents by the enclave's own intent.
    \* A writable share lets non-owners write, and supplies fresh metadata.
    /\ sentMeta' = IF s = "RW" THEN [sentMeta EXCEPT ![e] = m] ELSE sentMeta
    /\ snap'     = [snap EXCEPT ![e] = mem[e]]
    /\ UNCHANGED <<phase, mem>>

\* Edge call: the enclave chooses the sharing state; metadata iff RW.
StopShare(h, e) ==
    \E s \in Share, m \in Meta \cup {NoMeta} :
        /\ (s = "RW") <=> (m \in Meta)
        /\ Stop(h, e, s, m, CASE s = "NONE"  -> "share_none"
                              [] s = "RONLY" -> "share_ro"
                              [] s = "RW"    -> "share_rw")

\* Timer interrupt etc.: no sharing request.
StopInvoluntary(h, e) == Stop(h, e, "NONE", NoMeta, "invol")

Exit(h, e) == Stop(h, e, "NONE", NoMeta, "exit")

DestroyBegin(h, e) ==
    /\ ctx[h] = Host
    /\ state[e] \in {"FRESH", "STOPPED"}
    /\ phase[e] = "IDLE"
    /\ state' = [state EXCEPT ![e] = "DESTROYING"]
    /\ UNCHANGED <<share, meta, phase, runner, ctx, pmp, mem, lastStop,
                   sentMeta, snap>>

\* DestroyBody step 1: zero the ADM.
DestroyZero(e) ==
    /\ state[e] = "DESTROYING"
    /\ phase[e] = "IDLE"
    /\ mem'     = [mem EXCEPT ![e] = Zero]
    /\ phase'   = [phase EXCEPT ![e] = "ZEROED"]
    /\ UNCHANGED <<state, share, meta, runner, ctx, pmp, lastStop,
                   sentMeta, snap>>

\* DestroyBody steps 2-3: release the PMP entry and reset the SM state.
DestroyFree(e) ==
    /\ state[e] = "DESTROYING"
    /\ phase[e] = "ZEROED"
    /\ state'    = [state EXCEPT ![e] = "INVALID"]
    /\ pmp'      = [pmp EXCEPT ![e] = NoPerm]
    /\ share'    = [share EXCEPT ![e] = "NONE"]
    /\ meta'     = [meta EXCEPT ![e] = NoMeta]
    /\ phase'    = [phase EXCEPT ![e] = "IDLE"]
    /\ lastStop' = [lastStop EXCEPT ![e] = "none"]
    /\ sentMeta' = [sentMeta EXCEPT ![e] = NoMeta]
    /\ UNCHANGED <<runner, ctx, mem, snap>>

-----------------------------------------------------------------------------
(* Memory accesses (MODEL.typ Sections 5.2 and 5.3)                        *)

\* Hart h is adversarial with respect to e: host, or another enclave.
Adversarial(h, e) == ctx[h] = Host \/ \E e2 \in EIDs \ {e} : ctx[h] = Enc(e2)

EncWrite(h, e, d) ==
    /\ ctx[h] = Enc(e)
    /\ pmp[e][h] = "RW"
    /\ mem'     = [mem EXCEPT ![e] = d]
    /\ UNCHANGED <<state, share, meta, phase, runner, ctx, pmp, lastStop,
                   sentMeta, snap>>

AdvWrite(h, e, d) ==
    /\ Adversarial(h, e)
    /\ state[e] # "INVALID"
    /\ pmp[e][h] = "RW"
    /\ mem'     = [mem EXCEPT ![e] = d]
    /\ UNCHANGED <<state, share, meta, phase, runner, ctx, pmp, lastStop, sentMeta, snap>>

-----------------------------------------------------------------------------

\* Steps taken by hart h concerning enclave e, other than Create.
HartStep(h, e) ==
    \/ RunBegin(h, e)
    \/ ResumeBegin(h, e)
    \/ RevokeStep(h, e)
    \/ StopShare(h, e)
    \/ StopInvoluntary(h, e)
    \/ Exit(h, e)
    \/ DestroyBegin(h, e)
    \/ \E d \in Data : EncWrite(h, e, d) \/ AdvWrite(h, e, d)

\* SM-internal steps concerning enclave e, other than DestroyFree.
InternalStep(e) ==
    \/ RevokeDone(e)
    \/ ValidatePass(e)
    \/ ValidateFail(e)
    \/ DestroyZero(e)

Next ==
    \/ \E h \in Harts, e \in EIDs :
        \/ \E d \in Data, m0 \in Meta : Create(h, e, d, m0)
        \/ HartStep(h, e)
    \/ \E e \in EIDs : InternalStep(e) \/ DestroyFree(e)

Spec == Init /\ [][Next]_vars

-----------------------------------------------------------------------------
(* Intermediate properties (MODEL.typ Section 7.3)                         *)

KeepKinds == {"share_none", "share_ro", "invol", "exit"}

\* Created, stopped, or being run or resumed: not yet entered.
Pending(e) ==
    \/ state[e] \in {"FRESH", "STOPPED"}
    \/ state[e] = "RUNNING" /\ phase[e] # "IDLE"

\* L1: a hart that runs or enters an enclave is its runner.
L1_RunnerConsistent ==
    \A e \in EIDs, h \in Harts :
        /\ ctx[h] \in {Enc(e), Sm(e)} => (state[e] = "RUNNING" /\ runner[e] = h)
        /\ ctx[h] = Enc(e) => phase[e] = "IDLE"

\* L2: right after creation, no hart can access the ADM.
L2_InitialProtection ==
    \A e \in EIDs : state[e] = "FRESH" => \A h \in Harts : pmp[e][h] = "NONE"

\* L3: from the start of validation until the enclave is entered, no hart
\* has S/U-mode access; only the SM can touch the ADM.
L3_NoAccessDuringValidation ==
    \A e \in EIDs :
        phase[e] = "VALIDATING" => \A h \in Harts : pmp[e][h] = "NONE"

\* L4: while running, only the executing hart can access the ADM.
L4_ExclusiveWhileRunning ==
    \A e \in EIDs, h \in Harts :
        ctx[h] = Enc(e) =>
            /\ pmp[e][h] = "RW"
            /\ \A h2 \in Harts \ {h} : pmp[e][h2] = "NONE"

\* L5: nobody but the owner exceeds the sharing state chosen by the enclave.
L5_OnlyExplicitGrant ==
    \A e \in EIDs, h \in Harts :
        (ctx[h] # Enc(e) /\ state[e] # "INVALID") =>
            PermLeq(pmp[e][h], HostPerm(share[e]))

\* L6: a stop without a sharing request grants nothing to the host.
L6_NoGrantWithoutShare ==
    \A e \in EIDs :
        (state[e] = "STOPPED" /\ lastStop[e] \in {"invol", "exit"}) =>
            /\ share[e] = "NONE"
            /\ \A h \in Harts : pmp[e][h] = "NONE"

\* L7: after zeroing, the contents are zero unless shared writable.
L7_ZeroedBeforeRelease ==
    \A e \in EIDs : (phase[e] = "ZEROED" /\ share[e] # "RW") => mem[e] = Zero

\* A stronger form that does NOT hold: the contents are zero at release.
\* If the enclave is destroyed while shared as RW, the host can write
\* between zeroing and release.  Kept to document the counterexample.
L7_Strict ==
    [][\A e \in EIDs :
          (state[e] = "DESTROYING" /\ state'[e] = "INVALID") => mem[e] = Zero]_vars

\* L8: after creation and after a stop that grants write access, the
\* sharing state stays RW until the enclave is entered.
L8_PendingValidation ==
    \A e \in EIDs :
        (Pending(e) /\ lastStop[e] \notin KeepKinds) => share[e] = "RW"

\* L9: validation uses the metadata most recently supplied by a
\* legitimate source (Create, or the owner's writable stop).
L9_FreshMetadata ==
    \A e \in EIDs :
        (share[e] = "RW" /\ state[e] # "INVALID") => meta[e] = sentMeta[e]

\* L10: unless write access was granted, the contents while stopped and
\* while being resumed are those at the stop.
L10_ContentsPreserved ==
    \A e \in EIDs :
        (/\ state[e] = "STOPPED" \/ (state[e] = "RUNNING" /\ phase[e] # "IDLE")
         /\ lastStop[e] \in KeepKinds) => mem[e] = snap[e]

-----------------------------------------------------------------------------
(* Final properties (MODEL.typ Section 7.4)                                *)

\* E1: a hart other than the owner has a permission only within what the
\* enclave shared.
E1_Confidentiality ==
    \A e \in EIDs, h \in Harts :
        /\ (ctx[h] # Enc(e) /\ state[e] # "INVALID") =>
               PermLeq(pmp[e][h], HostPerm(share[e]))
        /\ ctx[h] = Enc(e) => \A h2 \in Harts \ {h} : pmp[e][h2] = "NONE"
        /\ (state[e] = "STOPPED" /\ lastStop[e] \in {"invol", "exit"}) =>
               (share[e] = "NONE" /\ pmp[e][h] = "NONE")
        /\ (phase[e] = "ZEROED" /\ share[e] # "RW") => mem[e] = Zero

\* E1 (at entry): the enclave is entered only when no hart holds a
\* permission.
E1_RevokedBeforeEnter ==
    [][\A e \in EIDs, h \in Harts :
          (ctx[h] # Enc(e) /\ ctx'[h] = Enc(e)) =>
              \A h2 \in Harts : pmp[e][h2] = "NONE"]_vars

\* E2: the contents the enclave finds when it is entered are the ones it
\* left, or the ones the SM validated; the two cases are exhaustive.
E2_Integrity ==
    [][\A e \in EIDs, h \in Harts :
          (ctx[h] # Enc(e) /\ ctx'[h] = Enc(e)) =>
              /\ mem'[e] = mem[e]
              /\ \/ lastStop[e] \in KeepKinds /\ mem[e] = snap[e]
                 \/ WF(mem[e], sentMeta[e])]_vars

-----------------------------------------------------------------------------
(* Reachability witnesses.  Each is the negation of a situation the model  *)
(* is expected to reach; TLC must report every one of them as violated.    *)
(* They guard against a model whose guards are so strong that the          *)
(* properties above hold vacuously.                                        *)

\* An enclave runs again after a writable share passed validation.
Reach_ResumedAfterRWShare ==
    ~ \E e \in EIDs, h \in Harts : ctx[h] = Enc(e) /\ lastStop[e] = "share_rw"

\* Two enclaves run at the same time.
Reach_TwoEnclavesRunning ==
    ~ \E e1, e2 \in EIDs, h1, h2 \in Harts :
        e1 # e2 /\ ctx[h1] = Enc(e1) /\ ctx[h2] = Enc(e2)

\* A shared ADM is writable from a hart that runs another enclave.
Reach_SharedVisibleToOtherEnclave ==
    ~ \E e1, e2 \in EIDs, h \in Harts :
        e1 # e2 /\ ctx[h] = Enc(e2) /\ pmp[e1][h] = "RW"

\* Revocation is observed half-way: some harts revoked, some not.
Reach_PartialRevocation ==
    ~ \E e \in EIDs, h1, h2 \in Harts :
        phase[e] = "REVOKING" /\ pmp[e][h1] = "NONE" /\ pmp[e][h2] # "NONE"

\* Validation of a writable share is about to fail.
Reach_ValidationFails ==
    ~ \E e \in EIDs :
        /\ phase[e] = "VALIDATING" /\ share[e] = "RW" /\ lastStop[e] = "share_rw"
        /\ ~WF(mem[e], meta[e])

=============================================================================
