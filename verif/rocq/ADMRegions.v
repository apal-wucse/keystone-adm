(** * Region placement and the permissions of the PMP entries

    The model of [ADM] is extended with the placement of each enclave's
    private memory (EPM) and ADM.  The permission a hart gets at an address
    is derived from the PMP entries:

<<
    priority   entry                 permission on hart h
    highest    SM region             none
    middle     EPM of enclave e      all if h runs e, otherwise none
    middle     ADM of enclave e      pmp e h
    lowest     host OS / UTM         (not modeled)
>>

    Addresses are an arbitrary type and a region is an arbitrary set of
    addresses; an entry matches exactly the addresses of its region.  The
    relative priority of the middle entries is not fixed: the theorems
    quantify over every entry that matches an address.

    For every reachable state:

    - The regions of the enclaves overlap neither each other nor the
      SM ([reachable_regions_disjoint]).
    - No enclave entry matches an address of the SM
      ([reachable_sm_excludes_enclave_entries]).
    - An address of an EPM is matched only by the EPM entry of its enclave
      ([reachable_epm_entry_permission_unique]), and the permission that applies to an address of
      an ADM is [pmp s e h] ([reachable_adm_entry_permission_matches_pmp]).

    Region disjointness is invariant and implies the permission properties. *)

From ADMVerif Require Import ADM.

Section Regions.

Variables Hart EID Data Meta Addr : Type.
Hypothesis hart_eq_dec : forall x y : Hart, {x = y} + {x <> y}.
Hypothesis eid_eq_dec : forall x y : EID, {x = y} + {x <> y}.
Variable Zero : Data.
Variable WF : Data -> Meta -> Prop.
(** Addresses occupied by the SM. *)
Variable SMRegion : Addr -> Prop.

Local Notation St := (ADM.St Hart EID Data Meta).
Local Notation state := (ADM.state Hart EID Data Meta).
Local Notation phase := (ADM.phase Hart EID Data Meta).
Local Notation ctx := (ADM.ctx Hart EID Data Meta).
Local Notation pmp := (ADM.pmp Hart EID Data Meta).
Local Notation Host := (ADM.Host EID).
Local Notation init := (ADM.init Hart EID Data Meta Zero).
Local Notation step :=
  (ADM.step Hart EID Data Meta hart_eq_dec eid_eq_dec Zero WF).
Local Notation reachable :=
  (ADM.reachable Hart EID Data Meta hart_eq_dec eid_eq_dec Zero WF).
Local Notation do_create := (ADM.do_create Hart EID Data Meta eid_eq_dec).
Local Notation do_destroy_free :=
  (ADM.do_destroy_free Hart EID Data Meta eid_eq_dec).

(** ** Regions *)

(** A region is a set of addresses. *)
Definition Region := Addr -> Prop.
Definition Empty (R : Region) : Prop := forall a, ~ R a.
Definition Disjoint (R1 R2 : Region) : Prop := forall a, R1 a -> R2 a -> False.
Definition Union (R1 R2 : Region) : Region := fun a => R1 a \/ R2 a.

Record RegionLayout := mkRegionLayout {
  epm : EID -> Region;   (* pages of e's private memory (empty if e does not exist) *)
  adm : EID -> Region    (* pages of e's ADM            (empty if e does not exist) *)
}.

(** The protected region of [e]. *)
Definition protected_region (r : RegionLayout) (e : EID) : Region := Union (epm r e) (adm r e).

(** [r] with the regions of [e] replaced by [Re] and [Ra]. *)
Definition set_enclave_regions (r : RegionLayout) (e : EID) (Re Ra : Region) : RegionLayout :=
  mkRegionLayout (fun x => if eid_eq_dec x e then Re else epm r x)
       (fun x => if eid_eq_dec x e then Ra else adm r x).

Definition empty_region : Region := fun _ => False.

(** Guard of a creation: the new regions overlap neither each other, the
    SM, nor any region of another enclave. *)
Definition NoOverlap (r : RegionLayout) (e : EID) (Re Ra : Region) : Prop :=
  Disjoint Re Ra /\ Disjoint (Union Re Ra) SMRegion /\
  forall e2, e2 <> e -> Disjoint (Union Re Ra) (protected_region r e2).

(** ** Transitions

    A creation picks the regions, the release at the end of a destruction
    returns both, and every other step leaves them unchanged.  [step_cases_by_enclave_lifecycle]
    below shows that the third constructor covers exactly the remaining
    steps of [ADM.step]. *)

Inductive region_step : St * RegionLayout -> St * RegionLayout -> Prop :=
| RegionCreate s r h e d m0 Re Ra :
    ctx s h = Host -> state s e = INVALID ->
    NoOverlap r e Re Ra -> ~ Empty Re -> ~ Empty Ra ->
    region_step (s, r) (do_create s e d m0, set_enclave_regions r e Re Ra)
| RegionRelease s r e :
    state s e = DESTROYING -> phase s e = ZEROED ->
    region_step (s, r) (do_destroy_free s e, set_enclave_regions r e empty_region empty_region)
| RegionLayoutUnchanged s s' r :
    step s s' ->
    (forall e, state s e = INVALID <-> state s' e = INVALID) ->
    region_step (s, r) (s', r).

(** The pairs reachable from [init] with every region empty. *)
Inductive region_reachable : St * RegionLayout -> Prop :=
| RegionReachableInit : region_reachable (init, mkRegionLayout (fun _ => empty_region) (fun _ => empty_region))
| RegionReachableStep p p' : region_reachable p -> region_step p p' -> region_reachable p'.

(** Without the regions, a step and a reachable pair are those of [ADM]. *)
Lemma region_step_projects_to_adm_step : forall p p', region_step p p' -> step (fst p) (fst p').
Proof.
  intros p p' H. destruct H; cbn.
  - eapply S_Create; eassumption.
  - eapply S_DestroyFree; eassumption.
  - assumption.
Qed.

Lemma region_reachable_projects_to_adm_reachable : forall p, region_reachable p -> reachable (fst p).
Proof.
  induction 1.
  - apply R_init.
  - eapply R_step; [eassumption | apply region_step_projects_to_adm_step; assumption].
Qed.

(** Every step from a reachable state is a creation, a release, or a step
    that keeps the set of existing enclaves. A creation in [region_step]
    additionally requires a choice of nonempty, disjoint regions.

    A transition that changes [state] has a guard on [state], except
    [S_ValidateFail]; there the enclave has a runner, so it is running. *)
Lemma step_cases_by_enclave_lifecycle : forall s s', reachable s -> step s s' ->
  (exists h e d m0, ctx s h = Host /\ state s e = INVALID /\
                    s' = do_create s e d m0) \/
  (exists e, state s e = DESTROYING /\ phase s e = ZEROED /\
             s' = do_destroy_free s e) \/
  (forall e, state s e = INVALID <-> state s' e = INVALID).
Proof.
  intros s s' R H.
  destruct H as [h e d m0 | | | | | | | | | | | | e | |];
    [left; exists h, e, d, m0; auto | ..
    | right; left; exists e; auto | | ];
    right; right; intro x;
    unfold do_begin, do_revoke_step, do_revoke_done, do_validate_pass,
      do_validate_fail, do_stop, do_destroy_begin, do_destroy_zero,
      do_enc_write, do_adv_write, updE; cbn;
    try destruct (eid_eq_dec x e); subst; try tauto;
    try (split; intro; intuition congruence).
  (* S_ValidateFail: the enclave has a runner, so it is RUNNING (inv_runner_phase_and_context) *)
  match goal with
  | Hr : _ = Some _ |- _ =>
      pose proof (proj1 (inv_runner_phase_and_context _ _ _ _ _ _
                           (inv_reachable Hart EID Data Meta hart_eq_dec
                              eid_eq_dec Zero WF s R) _ _ Hr))
  end.
  split; intro; congruence.
Qed.

(** ** Properties *)

(** Protected regions are pairwise disjoint. *)
Definition regions_disjoint (r : RegionLayout) : Prop :=
  (forall e, Disjoint (epm r e) (adm r e) /\ Disjoint (protected_region r e) SMRegion) /\
  (forall e1 e2, e1 <> e2 -> Disjoint (protected_region r e1) (protected_region r e2)).

(** Regions exist exactly while the enclave exists. *)
Definition regions_empty_iff_invalid (s : St) (r : RegionLayout) : Prop :=
  forall e, state s e = INVALID <-> (Empty (epm r e) /\ Empty (adm r e)).

(** Region disjointness is invariant.  [NoOverlap] gives it for the regions of a new
    enclave, a release empties two regions, and the other steps change
    none. *)
Lemma disjointness_invariant : forall p, region_reachable p -> regions_disjoint (snd p).
Proof.
  unfold regions_disjoint, Disjoint, protected_region, Union.
  induction 1 as [|p p' _ [IHwithin_enclave IHbetween_enclaves] H].
  - cbn. unfold empty_region. firstorder.
  - destruct H as [s r h e d m0 Re Ra _ _ [Hepm_adm_disjoint [Hsm_disjoint Hother_enclaves_disjoint]] _ _ | s r e _ _ | ];
      cbn in *; unfold Disjoint, Union, empty_region in *; [split | split | auto].
    + intro x. destruct (eid_eq_dec x e); [subst; split; auto | apply IHwithin_enclave].
    + intros e1 e2 Hne a.
      destruct (eid_eq_dec e1 e), (eid_eq_dec e2 e); subst;
        [congruence | | | apply (IHbetween_enclaves e1 e2 Hne a)].
      * exact (Hother_enclaves_disjoint e2 (fun E => Hne (eq_sym E)) a).
      * intros Hin_existing Hin_new. exact (Hother_enclaves_disjoint e1 Hne a Hin_new Hin_existing).
    + intro x. destruct (eid_eq_dec x e); [tauto | apply IHwithin_enclave].
    + intros e1 e2 Hne a.
      destruct (eid_eq_dec e1 e), (eid_eq_dec e2 e); try tauto.
      apply (IHbetween_enclaves e1 e2 Hne a).
Qed.

(** So is [regions_empty_iff_invalid]: a creation picks non-empty regions,
    a release empties them, and the other steps keep the set of existing
    enclaves. *)
Lemma region_lifecycle_invariant : forall p, region_reachable p ->
  regions_empty_iff_invalid (fst p) (snd p).
Proof.
  unfold regions_empty_iff_invalid, Empty.
  induction 1 as [|p p' _ IH H].
  - cbn. unfold empty_region. tauto.
  - destruct H as [s r h e d m0 Re Ra _ _ _ NRe NRa | s r e _ _ | s s' r _ Hi];
      cbn in *; intro x.
    + unfold updE; cbn. destruct (eid_eq_dec x e); [subst | apply IH].
      split; [discriminate | intros [E _]; contradiction].
    + unfold updE; cbn. destruct (eid_eq_dec x e); [subst | apply IH].
      unfold empty_region. tauto.
    + destruct (Hi x) as [Hinvalid_after Hinvalid_before]. destruct (IH x) as [Hinvalid_implies_empty Hempty_implies_invalid].
      split; intro Hx; [apply Hinvalid_implies_empty, Hinvalid_before, Hx | apply Hinvalid_after, Hempty_implies_invalid, Hx].
Qed.

(** ** Permissions derived from the PMP entries *)

(** Permission of an entry: everything, or a permission of [ADM.Perm]. *)
Inductive MPerm := MP_ALL | MP (p : Perm).

(** Permission of the EPM entry of [e] on hart [h]. *)
Definition EpmPerm (s : St) (h : Hart) (e : EID) : MPerm :=
  match ctx s h with
  | ADM.Enc _ e' => if eid_eq_dec e' e then MP_ALL else MP P_NONE
  | _ => MP P_NONE
  end.

(** [MatchPerms s r h a p]: [p] is the permission of some middle-priority
    entry of hart [h] that matches address [a]. *)
Definition MatchPerms (s : St) (r : RegionLayout) (h : Hart) (a : Addr) (p : MPerm)
  : Prop :=
  (exists e, epm r e a /\ p = EpmPerm s h e) \/
  (exists e, adm r e a /\ p = MP (pmp s e h)).

(** Consequences of region disjointness, for any state and any placement that satisfies
    it. *)
Section Derived.

Variables (s : St) (r : RegionLayout).
Hypothesis Hdisjoint : regions_disjoint r.

(** The SM region is matched by no enclave entry, so the
    highest-priority entry alone decides, and it grants nothing. *)
Lemma no_enclave_entry_matches_sm : forall a h p, SMRegion a -> ~ MatchPerms s r h a p.
Proof.
  intros a h p Ha [[e [He _]] | [e [He _]]];
    apply (proj2 (proj1 Hdisjoint e) a); unfold protected_region, Union; auto.
Qed.

(** Whatever the priority order of the middle entries, an address of the
    EPM of [e] is matched only by the EPM entry of [e]. *)
Lemma epm_entry_permission_unique : forall e h a p,
  epm r e a -> (MatchPerms s r h a p <-> p = EpmPerm s h e).
Proof.
  intros e h a p Ha. split.
  - intros [[e' [He' P]] | [e' [He' _]]];
      destruct (eid_eq_dec e' e); subst; auto; exfalso.
    + apply (proj2 Hdisjoint e' e n a); unfold protected_region, Union; auto.
    + apply (proj1 (proj1 Hdisjoint e) a); auto.
    + apply (proj2 Hdisjoint e' e n a); unfold protected_region, Union; auto.
  - intro P. left. eauto.
Qed.

(** Whatever the priority order, the permission that applies to an address
    of the ADM of [e] is exactly [pmp s e h].  So the theorems of [ADM]
    about [pmp] are about the addresses of the ADM. *)
Lemma adm_entry_permission_matches_pmp : forall e h a p,
  adm r e a -> (MatchPerms s r h a p <-> p = MP (pmp s e h)).
Proof.
  intros e h a p Ha. split.
  - intros [[e' [He' _]] | [e' [He' P]]];
      destruct (eid_eq_dec e' e); subst; auto; exfalso.
    + apply (proj1 (proj1 Hdisjoint e) a); auto.
    + apply (proj2 Hdisjoint e' e n a); unfold protected_region, Union; auto.
    + apply (proj2 Hdisjoint e' e n a); unfold protected_region, Union; auto.
  - intro P. right. eauto.
Qed.

End Derived.

(** ** Theorems for every reachable state

    The invariants and the lemmas above, for a reachable pair [(s, r)]. *)

Theorem reachable_regions_disjoint : forall s r,
  region_reachable (s, r) -> regions_disjoint r.
Proof. intros s r H. exact (disjointness_invariant _ H). Qed.

Theorem reachable_regions_empty_iff_invalid : forall s r,
  region_reachable (s, r) -> regions_empty_iff_invalid s r.
Proof. intros s r H. exact (region_lifecycle_invariant _ H). Qed.

Theorem reachable_sm_excludes_enclave_entries : forall s r a h p,
  region_reachable (s, r) -> SMRegion a -> ~ MatchPerms s r h a p.
Proof.
  intros s r a h p H. apply no_enclave_entry_matches_sm. exact (disjointness_invariant _ H).
Qed.

Theorem reachable_epm_entry_permission_unique : forall s r e h a p,
  region_reachable (s, r) -> epm r e a -> (MatchPerms s r h a p <-> p = EpmPerm s h e).
Proof.
  intros s r e h a p H. apply epm_entry_permission_unique. exact (disjointness_invariant _ H).
Qed.

Theorem reachable_adm_entry_permission_matches_pmp : forall s r e h a p,
  region_reachable (s, r) -> adm r e a ->
  (MatchPerms s r h a p <-> p = MP (pmp s e h)).
Proof.
  intros s r e h a p H. apply adm_entry_permission_matches_pmp. exact (disjointness_invariant _ H).
Qed.

(** The invariant of [ADM] holds in the extended model. *)
Theorem reachable_region_state_satisfies_adm_invariant : forall s r,
  region_reachable (s, r) -> Inv Hart EID Data Meta Zero s.
Proof.
  intros s r H. apply (inv_reachable Hart EID Data Meta hart_eq_dec eid_eq_dec
                         Zero WF s).
  exact (region_reachable_projects_to_adm_reachable _ H).
Qed.

End Regions.
