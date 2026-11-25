(** Every theorem of ADM.v must be closed under the global context, i.e.
    depend on no axiom.  [make prove] checks the output of this file. *)

From ADMVerif Require Import ADM ADMRegions.

Print Assumptions inv_reachable.
Print Assumptions L1_RunnerConsistent.
Print Assumptions L2_InitialProtection.
Print Assumptions L3_NoAccessDuringValidation.
Print Assumptions L4_ExclusiveWhileRunning.
Print Assumptions L5_OnlyExplicitGrant.
Print Assumptions L6_NoGrantWithoutShare.
Print Assumptions L7_ZeroedBeforeRelease.
Print Assumptions L8_PendingValidation.
Print Assumptions L9_FreshMetadata.
Print Assumptions L10_ContentsPreserved.
Print Assumptions E1_Confidentiality.
Print Assumptions E1_RevokedBeforeEnter.
Print Assumptions E2_Integrity.

Print Assumptions step_cases.
Print Assumptions reachableR_inv.
Print Assumptions K1_RegionsDisjoint_holds.
Print Assumptions K_RegionsFollowLifecycle_holds.
Print Assumptions K2_SMNotShadowed.
Print Assumptions K_EPMIsolated.
Print Assumptions K_ADMPermFaithful.
