(** * Confidentiality and integrity of the Additional Data Memory (ADM)

    The ADM is a memory region that an enclave can share with the host.
    The Security Monitor (SM) protects it with the PMP and validates its
    contents before the enclave is entered.  The SM, the enclaves and the
    adversary are modelled as a transition system, and two properties are
    proved for every reachable state:

    - E1 (confidentiality): a hart other than the owner has a permission
      only within what the enclave shared ([E1_Confidentiality]), and none
      when the enclave is entered ([E1_RevokedBeforeEnter]).
    - E2 (integrity): the contents the enclave finds when it is entered are
      the ones it left, or the ones the SM validated ([E2_Integrity]).  The
      two cases are exhaustive.

    The proof goes through an inductive invariant [Inv].  Its clauses
    [i_l1a], ..., [i_l10] give the intermediate properties L1-L10, and E1
    and E2 follow from these.

    The theorems hold for any number of harts and enclaves, any ADM
    contents and metadata, and any validation predicate [WF]. *)

Section ADM.

(** Harts, enclave IDs, ADM contents and metadata.  Only decidable equality
    on harts and on enclave IDs is assumed. *)
Variables Hart EID Data Meta : Type.
Hypothesis hart_eq_dec : forall x y : Hart, {x = y} + {x <> y}.
Hypothesis eid_eq_dec : forall x y : EID, {x = y} + {x <> y}.

(** The contents of a zeroed ADM. *)
Variable Zero : Data.
(** [WF d m]: the contents [d] pass validation against the metadata [m].
    No proof depends on what [WF] says. *)
Variable WF : Data -> Meta -> Prop.

(** Lifecycle state of an enclave. *)
Inductive EState := INVALID | FRESH | RUNNING | STOPPED | DESTROYING.
(** Sharing state: the permission the enclave grants on its ADM. *)
Inductive Share := SH_NONE | SH_RONLY | SH_RW.
(** Permission of a hart on an ADM. *)
Inductive Perm := P_NONE | P_R | P_RW.
(** Progress of the SM on an enclave: revoking the permissions, validating
    the contents, or having zeroed them for a destruction. *)
Inductive Phase := IDLE | REVOKING | VALIDATING | ZEROED.
(** How an enclave stopped most recently: not yet, with a sharing state,
    by an interrupt, or by an exit. *)
Inductive StopKind :=
  K_none | K_share_none | K_share_ro | K_share_rw | K_invol | K_exit.
(** Context of a hart: the host, enclave [e], or the SM entering [e]. *)
Inductive Ctx := Host | Enc (e : EID) | Sm (e : EID).

Record St := mkSt {
  state : EID -> EState;         (* lifecycle state *)
  share : EID -> Share;          (* sharing state *)
  meta : EID -> option Meta;     (* expected metadata *)
  phase : EID -> Phase;          (* SM-internal progress *)
  runner : EID -> option Hart;   (* hart executing / entering the enclave *)
  ctx : Hart -> Ctx;             (* context of each hart *)
  pmp : EID -> Hart -> Perm;     (* S/U-mode permission on the ADM *)
  mem : EID -> Data;             (* ADM contents *)
  (* auxiliary state: no transition reads it *)
  lastStop : EID -> StopKind;    (* how the enclave stopped most recently *)
  sentMeta : EID -> option Meta; (* metadata from a legitimate source *)
  snap : EID -> Data             (* contents at the most recent stop *)
}.

(** [f] with its value at [e] (at [h]) replaced by [v]. *)
Definition updE {A} (f : EID -> A) (e : EID) (v : A) : EID -> A :=
  fun x => if eid_eq_dec x e then v else f x.
Definition updH {A} (f : Hart -> A) (h : Hart) (v : A) : Hart -> A :=
  fun x => if hart_eq_dec x h then v else f x.

(** The permission that a sharing state grants. *)
Definition HostPerm (sh : Share) : Perm :=
  match sh with SH_NONE => P_NONE | SH_RONLY => P_R | SH_RW => P_RW end.

(** The order [P_NONE <= P_R <= P_RW]. *)
Definition PermLeq (p q : Perm) : Prop :=
  match p, q with
  | P_NONE, _ => True
  | P_R, P_NONE => False
  | P_R, _ => True
  | P_RW, P_RW => True
  | P_RW, _ => False
  end.

(** Validation against optional metadata; it fails when there is none. *)
Definition WFo (d : Data) (m : option Meta) : Prop :=
  match m with Some m => WF d m | None => False end.

(** The kind of a stop with sharing state [sh]. *)
Definition kind_of (sh : Share) : StopKind :=
  match sh with
  | SH_NONE => K_share_none
  | SH_RONLY => K_share_ro
  | SH_RW => K_share_rw
  end.

(** Initial state: no enclave exists and no hart has a permission. *)
Definition init : St :=
  mkSt (fun _ => INVALID) (fun _ => SH_NONE) (fun _ => None) (fun _ => IDLE)
       (fun _ => None) (fun _ => Host) (fun _ _ => P_NONE) (fun _ => Zero)
       (fun _ => K_none) (fun _ => None) (fun _ => Zero).

(** ** Post-states of the transitions

    Each function builds the state after a transition from the state [s]
    before it.  The guards are in [step] below. *)

Definition do_create (s : St) (e : EID) (d : Data) (m0 : Meta) : St :=
  mkSt (updE (state s) e FRESH) (updE (share s) e SH_RW)
       (updE (meta s) e (Some m0)) (phase s) (runner s) (ctx s)
       (updE (pmp s) e (fun _ => P_NONE)) (updE (mem s) e d)
       (updE (lastStop s) e K_none) (updE (sentMeta s) e (Some m0)) (snap s).

(** Hart [h] asks to run ([p = VALIDATING]) or to resume ([p = REVOKING])
    enclave [e], and becomes its runner inside the SM. *)
Definition do_begin (s : St) (h : Hart) (e : EID) (p : Phase) : St :=
  mkSt (updE (state s) e RUNNING) (share s) (meta s) (updE (phase s) e p)
       (updE (runner s) e (Some h)) (updH (ctx s) h (Sm e)) (pmp s) (mem s)
       (lastStop s) (sentMeta s) (snap s).

Definition do_revoke_step (s : St) (h : Hart) (e : EID) : St :=
  mkSt (state s) (share s) (meta s) (phase s) (runner s) (ctx s)
       (updE (pmp s) e (updH (pmp s e) h P_NONE)) (mem s)
       (lastStop s) (sentMeta s) (snap s).

Definition do_revoke_done (s : St) (e : EID) : St :=
  mkSt (state s) (share s) (meta s) (updE (phase s) e VALIDATING) (runner s)
       (ctx s) (pmp s) (mem s) (lastStop s) (sentMeta s) (snap s).

(** Hart [h] enters enclave [e].  The contents are left as they are. *)
Definition do_validate_pass (s : St) (e : EID) (h : Hart) : St :=
  mkSt (state s) (updE (share s) e SH_NONE) (updE (meta s) e None)
       (updE (phase s) e IDLE) (runner s) (updH (ctx s) h (Enc e))
       (updE (pmp s) e (updH (pmp s e) h P_RW)) (mem s)
       (lastStop s) (sentMeta s) (snap s).

Definition do_validate_fail (s : St) (e : EID) (h : Hart) : St :=
  mkSt (updE (state s) e DESTROYING) (share s) (meta s)
       (updE (phase s) e IDLE) (updE (runner s) e None)
       (updH (ctx s) h Host) (pmp s) (mem s)
       (lastStop s) (sentMeta s) (snap s).

(** Enclave [e] stops on hart [h] with sharing state [sh], metadata [m]
    and kind [k].  Without a share only [h] loses its permission; with a
    share every hart gets [HostPerm sh].  The metadata of a writable share
    and the contents at the stop are recorded. *)
Definition do_stop (s : St) (h : Hart) (e : EID) (sh : Share)
           (m : option Meta) (k : StopKind) : St :=
  mkSt (updE (state s) e STOPPED) (updE (share s) e sh) (updE (meta s) e m)
       (phase s) (updE (runner s) e None) (updH (ctx s) h Host)
       (match sh with
        | SH_NONE => updE (pmp s) e (updH (pmp s e) h P_NONE)
        | _ => updE (pmp s) e (fun _ => HostPerm sh)
        end)
       (mem s)
       (updE (lastStop s) e k)
       (match sh with SH_RW => updE (sentMeta s) e m | _ => sentMeta s end)
       (updE (snap s) e (mem s e)).

Definition do_destroy_begin (s : St) (e : EID) : St :=
  mkSt (updE (state s) e DESTROYING) (share s) (meta s) (phase s) (runner s)
       (ctx s) (pmp s) (mem s) (lastStop s) (sentMeta s) (snap s).

Definition do_destroy_zero (s : St) (e : EID) : St :=
  mkSt (state s) (share s) (meta s) (updE (phase s) e ZEROED) (runner s)
       (ctx s) (pmp s) (updE (mem s) e Zero)
       (lastStop s) (sentMeta s) (snap s).

Definition do_destroy_free (s : St) (e : EID) : St :=
  mkSt (updE (state s) e INVALID) (updE (share s) e SH_NONE)
       (updE (meta s) e None) (updE (phase s) e IDLE) (runner s) (ctx s)
       (updE (pmp s) e (fun _ => P_NONE)) (mem s)
       (updE (lastStop s) e K_none) (updE (sentMeta s) e None) (snap s).

(** A write by the enclave, and one by the adversary.  The post-states are
    the same; the guards differ. *)
Definition do_enc_write (s : St) (e : EID) (d : Data) : St :=
  mkSt (state s) (share s) (meta s) (phase s) (runner s) (ctx s) (pmp s)
       (updE (mem s) e d) (lastStop s) (sentMeta s) (snap s).

Definition do_adv_write (s : St) (e : EID) (d : Data) : St :=
  mkSt (state s) (share s) (meta s) (phase s) (runner s) (ctx s) (pmp s)
       (updE (mem s) e d) (lastStop s) (sentMeta s) (snap s).

(** Hart [h] is adversarial with respect to [e]: host, or another enclave. *)
Definition Adversarial (s : St) (h : Hart) (e : EID) : Prop :=
  ctx s h = Host \/ exists e2, e2 <> e /\ ctx s h = Enc e2.

(** ** Transition relation

    [step s s']: one transition takes [s] to [s'].  Any hart may take the
    next transition, so [step] covers every interleaving. *)

Inductive step (s : St) : St -> Prop :=
| S_Create h e d m0 :
    ctx s h = Host -> state s e = INVALID ->
    step s (do_create s e d m0)
| S_RunBegin h e :
    ctx s h = Host -> state s e = FRESH ->
    step s (do_begin s h e VALIDATING)
| S_ResumeBegin h e :
    ctx s h = Host -> state s e = STOPPED -> phase s e = IDLE ->
    step s (do_begin s h e REVOKING)
| S_RevokeStep h e :
    phase s e = REVOKING -> pmp s e h <> P_NONE ->
    step s (do_revoke_step s h e)
| S_RevokeDone e :
    phase s e = REVOKING -> (forall h, pmp s e h = P_NONE) ->
    step s (do_revoke_done s e)
| S_ValidatePass e h :
    phase s e = VALIDATING -> runner s e = Some h ->
    (share s e <> SH_RW \/ WFo (mem s e) (meta s e)) ->
    step s (do_validate_pass s e h)
| S_ValidateFail e h :
    phase s e = VALIDATING -> runner s e = Some h ->
    share s e = SH_RW -> ~ WFo (mem s e) (meta s e) ->
    step s (do_validate_fail s e h)
| S_StopShare h e sh m :
    ctx s h = Enc e -> state s e = RUNNING ->
    (sh = SH_RW <-> m <> None) ->
    step s (do_stop s h e sh m (kind_of sh))
| S_StopInvoluntary h e :
    ctx s h = Enc e -> state s e = RUNNING ->
    step s (do_stop s h e SH_NONE None K_invol)
| S_Exit h e :
    ctx s h = Enc e -> state s e = RUNNING ->
    step s (do_stop s h e SH_NONE None K_exit)
| S_DestroyBegin h e :
    ctx s h = Host -> (state s e = FRESH \/ state s e = STOPPED) ->
    phase s e = IDLE ->
    step s (do_destroy_begin s e)
| S_DestroyZero e :
    state s e = DESTROYING -> phase s e = IDLE ->
    step s (do_destroy_zero s e)
| S_DestroyFree e :
    state s e = DESTROYING -> phase s e = ZEROED ->
    step s (do_destroy_free s e)
| S_EncWrite h e d :
    ctx s h = Enc e -> pmp s e h = P_RW ->
    step s (do_enc_write s e d)
| S_AdvWrite h e d :
    Adversarial s h e -> state s e <> INVALID -> pmp s e h = P_RW ->
    step s (do_adv_write s e d).

(** The states reachable from [init]. *)
Inductive reachable : St -> Prop :=
| R_init : reachable init
| R_step s s' : reachable s -> step s s' -> reachable s'.

(** ** Inductive invariant

    Every clause is in prenex form so that the proof automation can
    instantiate it at every enclave and hart in sight.  The theorems L1-L10
    are derived from these clauses further below. *)

(** The stops that grant no write access. *)
Definition KeepKind (k : StopKind) : Prop :=
  k = K_share_none \/ k = K_share_ro \/ k = K_invol \/ k = K_exit.

Record Inv (s : St) : Prop := {
  (* L1: the hart that runs or enters an enclave *)
  i_l1a : forall e h, ctx s h = Enc e \/ ctx s h = Sm e -> runner s e = Some h;
  i_l1b : forall e h, runner s e = Some h ->
            state s e = RUNNING /\
            ((phase s e = IDLE /\ ctx s h = Enc e) \/
             ((phase s e = REVOKING \/ phase s e = VALIDATING) /\
              ctx s h = Sm e));
  (* L2-L6: permissions *)
  i_l2 : forall e h, state s e = FRESH -> pmp s e h = P_NONE;
  i_l3 : forall e h, phase s e = VALIDATING -> pmp s e h = P_NONE;
  i_l4 : forall e h h2, ctx s h = Enc e ->
           pmp s e h = P_RW /\ (h2 <> h -> pmp s e h2 = P_NONE);
  i_l5 : forall e h, ctx s h <> Enc e -> state s e <> INVALID ->
           (pmp s e h <> P_NONE -> share s e <> SH_NONE) /\
           (pmp s e h = P_RW -> share s e = SH_RW);
  i_l6 : forall e h, state s e = STOPPED ->
           lastStop s e = K_invol \/ lastStop s e = K_exit ->
           share s e = SH_NONE /\ pmp s e h = P_NONE;
  (* L7: the contents after zeroing *)
  i_l7 : forall e, phase s e = ZEROED -> share s e <> SH_RW -> mem s e = Zero;
  (* L8: the sharing state follows the most recent stop *)
  i_l8a : forall e, state s e = FRESH -> lastStop s e = K_none;
  i_l8b : forall e,
            state s e = FRESH \/ state s e = STOPPED \/
            (state s e = RUNNING /\ phase s e <> IDLE) ->
            lastStop s e = K_none \/ lastStop s e = K_share_rw ->
            share s e = SH_RW;
  i_l8c : forall e, state s e = STOPPED \/ state s e = RUNNING ->
            KeepKind (lastStop s e) -> share s e <> SH_RW;
  (* L9: the metadata *)
  i_l9 : forall e, share s e = SH_RW -> state s e <> INVALID ->
           meta s e = sentMeta s e;
  (* L10: the contents while no write access is granted *)
  i_l10 : forall e,
            state s e = STOPPED \/ (state s e = RUNNING /\ phase s e <> IDLE) ->
            KeepKind (lastStop s e) -> mem s e = snap s e
}.

(** ** Proof automation *)

(* Pose [p] unless a hypothesis of the same type is there already. *)
Ltac pose_new p :=
  let T := type of p in
  lazymatch goal with
  | _ : T |- _ => fail
  | _ => pose proof p
  end.

(* Instantiate every universally quantified hypothesis (of sort Prop) at
   every enclave and hart in the context. *)
Ltac inst :=
  repeat match goal with
  | H : forall e : EID, _, e0 : EID |- _ =>
      match type of H with
      | ?T => match type of T with Prop => pose_new (H e0) end
      end
  | H : forall h : Hart, _, h0 : Hart |- _ =>
      match type of H with
      | ?T => match type of T with Prop => pose_new (H h0) end
      end
  end.

(* Prove a premise built from equations, disequations, /\ and \/ . *)
Ltac leaf :=
  solve [ assumption | congruence
        | intro; congruence
        | split; leaf
        | left; leaf
        | right; leaf
        | match goal with |- KeepKind _ => unfold KeepKind; leaf end ].

(* Forward chaining over the instantiated hypotheses. *)
Ltac fwd :=
  repeat (try subst; match goal with
  | H : False |- _ => destruct H
  | H : _ /\ _ |- _ => destruct H
  | H : exists _, _ |- _ => destruct H
  | H : _ \/ _ |- _ => destruct H
  | H : ?A -> ?B |- _ =>
      let HA := fresh in
      assert (HA : A) by leaf; specialize (H HA); clear HA
  end).

(* Case analysis on the equality tests of [updE] and [updH]. *)
Ltac cases :=
  repeat match goal with
  | |- context [eid_eq_dec ?a ?b] => destruct (eid_eq_dec a b); try subst
  | |- context [hart_eq_dec ?a ?b] => destruct (hart_eq_dec a b); try subst
  | H : context [eid_eq_dec ?a ?b] |- _ => destruct (eid_eq_dec a b); try subst
  | H : context [hart_eq_dec ?a ?b] |- _ =>
      destruct (hart_eq_dec a b); try subst
  end.

(* Unfold the post-states and the derived notions. *)
Ltac unfold_all :=
  unfold do_create, do_begin, do_revoke_step, do_revoke_done,
    do_validate_pass, do_validate_fail, do_stop, do_destroy_begin,
    do_destroy_zero, do_destroy_free, do_enc_write, do_adv_write,
    Adversarial, KeepKind, kind_of, HostPerm, iff, not in *;
  cbn [state share meta phase runner ctx pmp mem lastStop sentMeta snap]
    in *.

(* Close the goal. *)
Ltac fin :=
  try solve [ congruence | assumption | tauto
            | repeat split; congruence
            | intuition congruence ].

(* Preservation of one clause by one transition.  [facts] poses the clauses
   of the invariant that the case analysis needs for the state before the
   transition. *)
Ltac crush facts :=
  (* the step hypothesis mentions the post-state; it is no longer needed
     and would only multiply the case splits below *)
  try match goal with H : step _ _ |- _ => clear H end;
  unfold_all; intros;
  repeat match goal with
  | sh : Share |- _ => destruct sh
  | |- context [match share ?s ?e with _ => _ end] =>
      destruct (share s e) eqn:?
  | H : context [match share ?s ?e with _ => _ end] |- _ =>
      destruct (share s e) eqn:?
  end;
  unfold_all; unfold updE, updH in *; cases;
  facts; inst; fwd; fin.

(** ** The invariant holds initially and is preserved *)

Lemma inv_init : Inv init.
Proof.
  constructor; unfold init, KeepKind; cbn; intros; fin.
Qed.

(** [s'] is one step after a state [s] that satisfies the invariant.
    [p_l1a], ..., [p_l10] are the clauses of the invariant for [s'].  Each
    proof analyses the transition and hands [crush] the clauses it needs
    for [s]. *)
Section Preservation.

Variables s s' : St.
Hypothesis HI : Inv s.
Hypothesis Hst : step s s'.

(* The clauses of the invariant for [s]. *)
Ltac L1a := pose proof (i_l1a s HI).
Ltac L1b := pose proof (i_l1b s HI).
Ltac L2 := pose proof (i_l2 s HI).
Ltac L3 := pose proof (i_l3 s HI).
Ltac L4 := pose proof (i_l4 s HI).
Ltac L5 := pose proof (i_l5 s HI).
Ltac L6 := pose proof (i_l6 s HI).
Ltac L7 := pose proof (i_l7 s HI).
Ltac L8a := pose proof (i_l8a s HI).
Ltac L8b := pose proof (i_l8b s HI).
Ltac L8c := pose proof (i_l8c s HI).
Ltac L9 := pose proof (i_l9 s HI).
Ltac L10 := pose proof (i_l10 s HI).

Lemma p_l1a : forall e h, ctx s' h = Enc e \/ ctx s' h = Sm e -> runner s' e = Some h.
Proof. destruct Hst; crush ltac:(L1a; L1b). Qed.

Lemma p_l1b : forall e h, runner s' e = Some h ->
  state s' e = RUNNING /\
  ((phase s' e = IDLE /\ ctx s' h = Enc e) \/
  ((phase s' e = REVOKING \/ phase s' e = VALIDATING) /\
  ctx s' h = Sm e)).
Proof. destruct Hst; crush ltac:(L1a; L1b). Qed.

Lemma p_l2 : forall e h, state s' e = FRESH -> pmp s' e h = P_NONE.
Proof. destruct Hst; crush ltac:(L1a; L1b; L2). Qed.

Lemma p_l3 : forall e h, phase s' e = VALIDATING -> pmp s' e h = P_NONE.
Proof. destruct Hst; crush ltac:(L1a; L1b; L2; L3). Qed.

Lemma p_l4 : forall e h h2, ctx s' h = Enc e ->
  pmp s' e h = P_RW /\ (h2 <> h -> pmp s' e h2 = P_NONE).
Proof. destruct Hst; crush ltac:(L1a; L1b; L3; L4). Qed.

Lemma p_l5 : forall e h, ctx s' h <> Enc e -> state s' e <> INVALID ->
  (pmp s' e h <> P_NONE -> share s' e <> SH_NONE) /\
  (pmp s' e h = P_RW -> share s' e = SH_RW).
Proof. destruct Hst; crush ltac:(L1a; L1b; L3; L4; L5). Qed.

Lemma p_l6 : forall e h, state s' e = STOPPED ->
  lastStop s' e = K_invol \/ lastStop s' e = K_exit ->
  share s' e = SH_NONE /\ pmp s' e h = P_NONE.
Proof. destruct Hst; crush ltac:(L1a; L1b; L4; L6). Qed.

Lemma p_l7 : forall e, phase s' e = ZEROED -> share s' e <> SH_RW -> mem s' e = Zero.
Proof. destruct Hst; crush ltac:(L1a; L1b; L5; L7). Qed.

Lemma p_l8a : forall e, state s' e = FRESH -> lastStop s' e = K_none.
Proof. destruct Hst; crush ltac:(L1a; L1b; L8a). Qed.

Lemma p_l8b : forall e,
  state s' e = FRESH \/ state s' e = STOPPED \/
  (state s' e = RUNNING /\ phase s' e <> IDLE) ->
  lastStop s' e = K_none \/ lastStop s' e = K_share_rw ->
  share s' e = SH_RW.
Proof. destruct Hst; crush ltac:(L1a; L1b; L8a; L8b). Qed.

Lemma p_l8c : forall e, state s' e = STOPPED \/ state s' e = RUNNING ->
  KeepKind (lastStop s' e) -> share s' e <> SH_RW.
Proof. destruct Hst; crush ltac:(L8a; L8c). Qed.

Lemma p_l9 : forall e, share s' e = SH_RW -> state s' e <> INVALID ->
  meta s' e = sentMeta s' e.
Proof. destruct Hst; crush ltac:(L1b; L9). Qed.

Lemma p_l10 : forall e,
  state s' e = STOPPED \/ (state s' e = RUNNING /\ phase s' e <> IDLE) ->
  KeepKind (lastStop s' e) -> mem s' e = snap s' e.
Proof. destruct Hst; crush ltac:(L1a; L1b; L5; L8a; L8c; L10). Qed.

Lemma inv_step : Inv s'.
Proof.
  constructor.
  - exact p_l1a. - exact p_l1b. - exact p_l2. - exact p_l3. - exact p_l4. - exact p_l5. - exact p_l6. - exact p_l7. - exact p_l8a. - exact p_l8b. - exact p_l8c. - exact p_l9. - exact p_l10.
Qed.

End Preservation.

(** The invariant holds in every reachable state. *)
Theorem inv_reachable : forall s, reachable s -> Inv s.
Proof.
  induction 1.
  - exact inv_init.
  - eapply inv_step; eassumption.
Qed.

(** ** Intermediate properties and E1, for every reachable state *)

Section StateProperties.

Variable s : St.
Hypothesis R : reachable s.

Let Hinv : Inv s := inv_reachable s R.

(** L1: a hart that runs or enters an enclave is its runner, and the
    enclave is running. *)
Theorem L1_RunnerConsistent : forall e h,
  ctx s h = Enc e \/ ctx s h = Sm e ->
  state s e = RUNNING /\ runner s e = Some h.
Proof.
  intros e h H. pose proof (i_l1a s Hinv e h H) as Hr.
  destruct (i_l1b s Hinv e h Hr). auto.
Qed.

(** L2: right after creation, no hart has a permission. *)
Theorem L2_InitialProtection : forall e h,
  state s e = FRESH -> pmp s e h = P_NONE.
Proof. exact (i_l2 s Hinv). Qed.

(** L3: during validation, no hart has a permission. *)
Theorem L3_NoAccessDuringValidation : forall e h,
  phase s e = VALIDATING -> pmp s e h = P_NONE.
Proof. exact (i_l3 s Hinv). Qed.

(** L4: while an enclave runs, its hart has read-write permission and no
    other hart has any.  This is [i_l4] with the quantifier over [h2] moved
    inside. *)
Theorem L4_ExclusiveWhileRunning : forall e h,
  ctx s h = Enc e ->
  pmp s e h = P_RW /\ forall h2, h2 <> h -> pmp s e h2 = P_NONE.
Proof.
  intros e h H. split.
  - exact (proj1 (i_l4 s Hinv e h h H)).
  - intros h2. exact (proj2 (i_l4 s Hinv e h h2 H)).
Qed.

(** L5: a hart that does not run the enclave has at most the permission
    that the sharing state grants.  [i_l5] states the same order by
    equations; the proof checks the nine pairs of values. *)
Theorem L5_OnlyExplicitGrant : forall e h,
  ctx s h <> Enc e -> state s e <> INVALID ->
  PermLeq (pmp s e h) (HostPerm (share s e)).
Proof.
  intros e h H1 H2. destruct (i_l5 s Hinv e h H1 H2) as [Ha Hb].
  destruct (pmp s e h), (share s e); cbn; try exact Logic.I; exfalso;
    first [ apply Ha; congruence | pose proof (Hb eq_refl); congruence ].
Qed.

(** L6: after an involuntary stop or an exit, the ADM is not shared and no
    hart has a permission. *)
Theorem L6_NoGrantWithoutShare : forall e h,
  state s e = STOPPED -> lastStop s e = K_invol \/ lastStop s e = K_exit ->
  share s e = SH_NONE /\ pmp s e h = P_NONE.
Proof. exact (i_l6 s Hinv). Qed.

(** L7: after zeroing, the contents are zero unless the ADM is shared
    writable. *)
Theorem L7_ZeroedBeforeRelease : forall e,
  phase s e = ZEROED -> share s e <> SH_RW -> mem s e = Zero.
Proof. exact (i_l7 s Hinv). Qed.

(** L8: after creation and after a writable share, the sharing state stays
    writable until the enclave is entered.  This is [i_l8b]: a kind of
    stop outside [KeepKind] is [K_none] or [K_share_rw]. *)
Theorem L8_PendingValidation : forall e,
  state s e = FRESH \/ state s e = STOPPED \/
  (state s e = RUNNING /\ phase s e <> IDLE) ->
  ~ KeepKind (lastStop s e) -> share s e = SH_RW.
Proof.
  intros e Hst Hk. apply (i_l8b s Hinv e Hst).
  unfold KeepKind in Hk. destruct (lastStop s e); auto; exfalso; apply Hk; auto.
Qed.

(** L9: during a writable share, the metadata the SM holds is the one from
    a legitimate source. *)
Theorem L9_FreshMetadata : forall e,
  share s e = SH_RW -> state s e <> INVALID -> meta s e = sentMeta s e.
Proof. exact (i_l9 s Hinv). Qed.

(** L10: unless write access was granted, the contents while stopped and
    while being resumed are those at the stop. *)
Theorem L10_ContentsPreserved : forall e,
  state s e = STOPPED \/ (state s e = RUNNING /\ phase s e <> IDLE) ->
  KeepKind (lastStop s e) -> mem s e = snap s e.
Proof. exact (i_l10 s Hinv). Qed.

(** E1 (confidentiality): a hart other than the owner has a permission
    only within what the enclave shared.  The four parts are L5, the
    second half of L4, L6 and L7. *)
Theorem E1_Confidentiality : forall e h,
  (ctx s h <> Enc e -> state s e <> INVALID ->
   PermLeq (pmp s e h) (HostPerm (share s e))) /\
  (ctx s h = Enc e -> forall h2, h2 <> h -> pmp s e h2 = P_NONE) /\
  (state s e = STOPPED -> lastStop s e = K_invol \/ lastStop s e = K_exit ->
   share s e = SH_NONE /\ pmp s e h = P_NONE) /\
  (phase s e = ZEROED -> share s e <> SH_RW -> mem s e = Zero).
Proof.
  intros e h. repeat split.
  - exact (L5_OnlyExplicitGrant e h).
  - intro H. exact (proj2 (L4_ExclusiveWhileRunning e h H)).
  - exact (proj1 (L6_NoGrantWithoutShare e h H H0)).
  - exact (proj2 (L6_NoGrantWithoutShare e h H H0)).
  - exact (L7_ZeroedBeforeRelease e).
Qed.

End StateProperties.

(** ** E1 and E2 at the entry into the enclave

    A step from [s] to [s'] enters enclave [e] on hart [h] when
    [ctx s h <> Enc e] and [ctx s' h = Enc e]. *)

Section StepProperties.

Variables s s' : St.
Hypothesis R : reachable s.
Hypothesis Hst : step s s'.

Let Hinv : Inv s := inv_reachable s R.

(** The enclave is entered only out of the validation phase, by a
    transition that leaves the contents as they are: of all transitions,
    only [S_ValidatePass] puts a hart into [Enc e]. *)
Lemma enter_from_validation : forall e h,
  ctx s h <> Enc e -> ctx s' h = Enc e ->
  phase s e = VALIDATING /\ state s e = RUNNING /\ mem s' e = mem s e /\
  (share s e <> SH_RW \/ WFo (mem s e) (meta s e)).
Proof.
  intros e h Hn He. pose proof (i_l1a s Hinv) as A. pose proof (i_l1b s Hinv) as B.
  destruct Hst; unfold_all; unfold updE, updH in *; cbn in *; cases;
    try congruence; try contradiction.
  all: match goal with He : Enc _ = Enc _ |- _ => injection He as ?; subst end.
  all: match goal with
       | Hr : runner s ?e = Some ?h |- _ => destruct (B e h Hr) as [? _]
       end.
  all: repeat split; auto.
Qed.

(** E1 (at entry): no hart holds a permission when the enclave is entered.
    The step leaves the validation phase, where L3 applies. *)
Theorem E1_RevokedBeforeEnter : forall e h,
  ctx s h <> Enc e -> ctx s' h = Enc e ->
  forall h2, pmp s e h2 = P_NONE.
Proof.
  intros e h Hn He h2. destruct (enter_from_validation e h Hn He) as [Hp _].
  exact (i_l3 s Hinv e h2 Hp).
Qed.

(** E2 (integrity): the contents the enclave finds when it is entered are
    the ones it left, or the ones the SM validated.

    The proof is by cases on the kind of the most recent stop.  For a kind
    in [KeepKind] the contents are those at the stop (L10).  For the other
    two the sharing state is writable (L8), so the step validated the
    contents, against the metadata from a legitimate source (L9).

    The theorem says that the contents were validated, not what validated
    contents satisfy: [WF] is arbitrary. *)
Theorem E2_Integrity : forall e h,
  ctx s h <> Enc e -> ctx s' h = Enc e ->
  mem s' e = mem s e /\
  ((KeepKind (lastStop s e) /\ mem s e = snap s e) \/
   WFo (mem s e) (sentMeta s e)).
Proof.
  intros e h Hn He.
  destruct (enter_from_validation e h Hn He) as [Hp [Hs [Hm Hw]]].
  split; [exact Hm|].
  assert (Hst' : state s e = STOPPED \/ (state s e = RUNNING /\ phase s e <> IDLE)).
  { right. split; [exact Hs|congruence]. }
  assert (Hst2 : state s e = FRESH \/ state s e = STOPPED \/
                 (state s e = RUNNING /\ phase s e <> IDLE)).
  { right. exact Hst'. }
  destruct (lastStop s e) eqn:K.
  (* K_none, K_share_rw: validated *)
  1,4: right;
       assert (Hrw : share s e = SH_RW) by (apply (i_l8b s Hinv e Hst2); rewrite K; auto);
       destruct Hw as [Hw|Hw]; [contradiction|];
       rewrite <- (i_l9 s Hinv e Hrw); [exact Hw|congruence].
  (* the other kinds: left as they were *)
  all: left; assert (Hk : KeepKind (lastStop s e)) by (rewrite K; unfold KeepKind; auto);
       split; [rewrite <- K; exact Hk|exact (i_l10 s Hinv e Hst' Hk)].
Qed.

End StepProperties.

End ADM.
