// Appendix A of MODEL.typ and MODEL.en.typ, and Section 2 of PROOF.typ,
// PROOF.en.typ, SUMMARY.typ and SUMMARY.en.typ (with full: true): the
// definitions and theorems of verif/rocq/ADM.v and ADMRegions.v as formulas.
// The formulas are shared; only the prose depends on the language.

// fields of a state
#let st = math.op("state")
#let sh = math.op("share")
#let mt = math.op("meta")
#let ph = math.op("phase")
#let rn = math.op("runner")
#let cx = math.op("ctx")
#let pm = math.op("pmp")
#let mm = math.op("mem")
#let ls = math.op("lastStop")
#let sm = math.op("sentMeta")
#let sn = math.op("snap")
#let epm = math.op("epm")
#let adm = math.op("adm")
// derived notions
#let hp = math.op("hostPerm")
#let Adv = math.op("Adv")
#let Keep = math.op("Keep")
#let WFo = math.op("WF")
#let Reach = math.op("Reach")
#let ReachR = $Reach_"R"$
#let toR = $attach(->, br: "R")$
#let Inv = math.op("Inv")
#let Prot = math.op("Prot")
#let MP = math.op("Match")
#let EP = math.op("EpmPerm")
#let Enc = math.op("Enc")
#let Sm = math.op("Sm")
#let SMR = math.op("SMRegion")
// constants
#let c(s) = math.upright(text(size: 0.85em, s))
#let l(s) = math.upright(s)
#let Host = c("HOST")
#let INVALID = c("INVALID")
#let FRESH = c("FRESH")
#let RUNNING = c("RUNNING")
#let STOPPED = c("STOPPED")
#let DESTROYING = c("DESTROYING")
#let IDLE = c("IDLE")
#let REVOKING = c("REVOKING")
#let VALIDATING = c("VALIDATING")
#let ZEROED = c("ZEROED")
#let NONE = c("NONE")
#let RONLY = c("RONLY")
#let Rd = c("R")
#let RW = c("RW")
#let ALL = c("ALL")
#let tt = l("true")
#let ff = l("false")
#let invol = l("invol")
#let exit = l("exit")
#let knone = l("none")
#let sharenone = l("share_none")
#let sharero = l("share_ro")
#let sharerw = l("share_rw")

#let rocq-appendix(lang, prefix: "A", title: auto, full: false, regions: true) = {
  let t(ja, en) = if lang == "ja" { ja } else { en }
  let pend = $(st(e) in {FRESH, STOPPED} or (st(e) = RUNNING and ph(e) != IDLE))$
  let inv-clauses = (
    [L1a], [$cx(h) in {Enc(e), Sm(e)} ==> rn(e) = h$],
    [L1b], [$rn(e) = h ==> st(e) = RUNNING and ((ph(e) = IDLE and cx(h) = Enc(e)) or (ph(e) in {REVOKING, VALIDATING} and cx(h) = Sm(e)))$],
    [L2], [$st(e) = FRESH ==> pm(e, h) = NONE$],
    [L3], [$ph(e) = VALIDATING ==> pm(e, h) = NONE$],
    [L4], [$cx(h) = Enc(e) ==> pm(e, h) = RW and (h' != h ==> pm(e, h') = NONE)$],
    [L5], [$cx(h) != Enc(e) and st(e) != INVALID ==> (pm(e, h) != NONE ==> sh(e) != NONE) and (pm(e, h) = RW ==> sh(e) = RW)$],
    [L6], [$st(e) = STOPPED and ls(e) in {invol, exit} ==> sh(e) = NONE and pm(e, h) = NONE$],
    [L7], [$ph(e) = ZEROED and sh(e) != RW ==> mm(e) = 0$],
    [L8a], [$st(e) = FRESH ==> ls(e) = knone$],
    [L8b], [$pend and ls(e) in {knone, sharerw} ==> sh(e) = RW$],
    [L8c], [$st(e) in {STOPPED, RUNNING} and Keep(ls(e)) ==> sh(e) != RW$],
    [L9], [$sh(e) = RW and st(e) != INVALID ==> mt(e) = sm(e)$],
    [L10], [$(st(e) = STOPPED or (st(e) = RUNNING and ph(e) != IDLE)) and Keep(ls(e)) ==> mm(e) = sn(e)$],
  )
  let state-gloss = (
    [L1], [`context_identifies_running_enclave_and_runner`], t([エンクレーブを実行中または進入中の hart は、そのエンクレーブの実行 hart である], [a hart that runs or enters an enclave is the runner of that enclave]),
    [L2], [`no_pmp_access_when_fresh`], t([作成直後は、どの hart も ADM にアクセスできない], [right after creation, no hart can access the ADM]),
    [L3], [`no_pmp_access_during_validation`], t([検証中は、どの hart もアクセスできない], [during validation, no hart has access]),
    [L4], [`exclusive_pmp_access_while_executing`], t([実行中は、実行している hart だけが読み書きでき、他の hart はアクセスできない], [while the enclave runs, only the hart that runs it can read and write; no other hart has access]),
    [L5], [`nonowner_permission_bounded_by_share`], t([エンクレーブの外の hart の権限は、共有状態が許す範囲を超えない], [a hart outside the enclave has no more permission than the sharing state grants]),
    [L6], [`no_access_after_interrupt_or_exit`], t([割り込みによる停止と exit の後は、共有されず、どの hart もアクセスできない], [after an involuntary stop or an exit, the ADM is not shared and no hart has access]),
    [L7], [`zeroed_contents_without_write_share`], t([ゼロ化の後は、書き込み可能な共有中でなければ内容はゼロである], [after zeroing, the contents are zero unless the ADM is shared writable]),
    [L8], [`write_share_pending_entry`], t([作成の後と、書き込みを許す停止の後は、エンクレーブに入るまで共有状態が RW のままである（検証待ち）], [after creation and after a stop that grants write access, the sharing state stays RW until the enclave is entered (validation is pending)]),
    [L9], [`write_share_metadata_matches_source`], t([書き込み可能な共有の間、SM が持つメタデータは正当な出所から渡されたものである], [during a writable share, the metadata held by the SM is the one from a legitimate source]),
    [L10], [`contents_match_stop_snapshot`], t([書き込みを許していなければ、停止中と再開の処理中の内容は停止時のままである], [unless write access was granted, the contents while stopped and while being resumed are those at the stop]),
    [E1], [`adm_confidentiality`], t([所有者以外の hart が権限を持つのは、エンクレーブが共有した範囲に限る], [a hart other than the owner has a permission only within what the enclave shared]),
  )
  let state-thms = (
    [L1], [$cx(h) in {Enc(e), Sm(e)} ==> st(e) = RUNNING and rn(e) = h$],
    [L2], [$st(e) = FRESH ==> pm(e, h) = NONE$],
    [L3], [$ph(e) = VALIDATING ==> pm(e, h) = NONE$],
    [L4], [$cx(h) = Enc(e) ==> pm(e, h) = RW and forall h' != h. thick pm(e, h') = NONE$],
    [L5], [$cx(h) != Enc(e) and st(e) != INVALID ==> pm(e, h) <= hp(sh(e))$],
    [L6], [$st(e) = STOPPED and ls(e) in {invol, exit} ==> sh(e) = NONE and pm(e, h) = NONE$],
    [L7], [$ph(e) = ZEROED and sh(e) != RW ==> mm(e) = 0$],
    [L8], [$pend and not Keep(ls(e)) ==> sh(e) = RW$],
    [L9], [$sh(e) = RW and st(e) != INVALID ==> mt(e) = sm(e)$],
    [L10], [$(st(e) = STOPPED or (st(e) = RUNNING and ph(e) != IDLE)) and Keep(ls(e)) ==> mm(e) = sn(e)$],
    [E1], [$(cx(h) != Enc(e) and st(e) != INVALID ==> pm(e, h) <= hp(sh(e)))$ \
      $and (cx(h) = Enc(e) ==> forall h' != h. thick pm(e, h') = NONE)$ \
      $and (st(e) = STOPPED and ls(e) in {invol, exit} ==> sh(e) = NONE and pm(e, h) = NONE)$ \
      $and (ph(e) = ZEROED and sh(e) != RW ==> mm(e) = 0)$],
  )
  let step-gloss = (
    [E1], [`no_pmp_access_before_entry`], t([エンクレーブに入る直前には、どの hart も PMP 権限を持たない], [immediately before entry, no hart has PMP access]),
    [E2], [`entry_contents_preserved_or_validated`], t([エンクレーブに入る時点の内容は、自分が残した内容か、SM が検証した内容である], [the contents when the enclave is entered are what it left or what the SM validated]),
  )
  let step-thms = (
    [E1], [$cx_sigma (h) != Enc(e) and cx_(sigma') (h) = Enc(e) ==> forall h'. thick pm_sigma (e, h') = NONE$],
    [E2], [$cx_sigma (h) != Enc(e) and cx_(sigma') (h) = Enc(e) ==> mm_(sigma') (e) = mm_sigma (e)$ \
      $quad and ((Keep(ls_sigma (e)) and mm_sigma (e) = sn_sigma (e)) or WFo(mm_sigma (e), sm_sigma (e)))$],
  )
  let gloss(..rows) = table(
    columns: (1fr, 9fr, 8fr),
    table.header([*ID*], [*Rocq*], [*#t("意味", "Meaning")*]),
    ..rows,
  )
  let rules(..rows) = table(
    columns: (3fr, 7fr, 10fr),
    table.header(
      [*#t("遷移", "Transition")*], [*#t("前提", "Premises")*], [*#t("遷移後の状態", "Post-state")*],
    ),
    ..rows,
  )
  let thms(..rows) = table(
    columns: (2fr, 15fr),
    table.header([*ID*], [*#t("定理", "Theorem")*]),
    ..rows,
  )

  [
    = #(if title == auto { t("付録 A. Rocq で証明した定理", "Appendix A. Theorems proved in Rocq") } else { title })

    #t(
      [`verif/rocq/ADM.v`#(if regions [ と `ADMRegions.v`]) の定義と定理を数式で書いたもの。名前は Rocq のものと同じである。],
      [The definitions and theorems of `verif/rocq/ADM.v`#(if regions [ and `ADMRegions.v`]) as formulas. The names are those of the Rocq text.],
    )

    == #(prefix + t(".1 状態", ".1 States"))

    #t(
      [$H$（hart）、$E$（エンクレーブ ID）、$D$（ADM の内容）、$M$（メタデータ）は任意の型で、$H$ と $E$ は等号が決定可能とする。$0 in D$ はゼロ化した内容、$WFo subset.eq D times M$ は任意の述語である。$bot$ は「なし」を表す。],
      [$H$ (harts), $E$ (enclave IDs), $D$ (ADM contents) and $M$ (metadata) are arbitrary types; equality on $H$ and $E$ is decidable. $0 in D$ is the zeroed contents, and $WFo subset.eq D times M$ is an arbitrary predicate. $bot$ stands for "none".],
    )

    #t([状態 $sigma$ は次の関数の組である。], [A state $sigma$ is a tuple of the following functions.])

    $
      st &: E -> {INVALID, FRESH, RUNNING, STOPPED, DESTROYING} \
      sh &: E -> {NONE, RONLY, RW} \
      mt, sm &: E -> M union {bot} \
      ph &: E -> {IDLE, REVOKING, VALIDATING, ZEROED} \
      rn &: E -> H union {bot} \
      cx &: H -> {Host} union {Enc(e), Sm(e) | e in E} \
      pm &: E times H -> {NONE, Rd, RW} \
      mm, sn &: E -> D \
      ls &: E -> {knone, sharenone, sharero, sharerw, invol, exit}
    $


    #if full [
      #t(
        [各関数の意味は次のとおり。\* をつけたものは証明のための補助変数で、SM の実装に対応する値はない。],
        [The functions mean the following. Those marked with \* are auxiliary variables of the proof, with no counterpart in the implementation of the SM.],
      )
      #table(
        columns: (2fr, 12fr),
        table.header([*#t("関数", "Function")*], [*#t("意味", "Meaning")*]),
        [$st(e)$], [#t([エンクレーブ $e$ のライフサイクルの状態], [the lifecycle state of enclave $e$])],
        [$sh(e)$], [#t([共有状態（$e$ が ADM についてホストに与えている権限）], [the sharing state (the permission $e$ grants the host on its ADM)])],
        [$mt(e)$], [#t([SM が検証に使うメタデータ], [the metadata the SM validates against])],
        [$ph(e)$], [#t([SM の処理の進行（権限の回収中、検証中、ゼロ化済み）], [the progress inside the SM (revoking, validating, zeroed)])],
        [$rn(e)$], [#t([$e$ を実行中、または $e$ に入る処理中の hart], [the hart that executes $e$ or is entering it])],
        [$cx(h)$], [#t([hart $h$ の文脈：ホスト、エンクレーブ $e$ の実行（$Enc(e)$）、$e$ に入るための SM の処理（$Sm(e)$）], [the context of hart $h$: the host, executing enclave $e$ ($Enc(e)$), or the SM entering $e$ ($Sm(e)$)])],
        [$pm(e, h)$], [#t([hart $h$ が S/U モードで $e$ の ADM に持つ権限（PMP の設定）], [the permission of hart $h$ in S/U mode on the ADM of $e$ (the PMP setting)])],
        [$mm(e)$], [#t([$e$ の ADM の内容], [the contents of the ADM of $e$])],
        [$ls(e)$ \*], [#t([直近の停止の種類（共有つきの停止、割り込みによる停止、exit）], [how $e$ stopped most recently (stop with a share, involuntary stop, exit)])],
        [$sm(e)$ \*], [#t([正当な出所（作成時、または $e$ 自身の停止）から渡されたメタデータ], [the metadata from a legitimate source (creation, or a stop by $e$ itself)])],
        [$sn(e)$ \*], [#t([直近の停止時の内容], [the contents at the most recent stop])],
      )
    ]

    #t(
      [必要なときは $st_sigma (e)$ のように状態を添える。補助の定義は次のとおり。],
      [Where needed, the state is written as a subscript, as in $st_sigma (e)$. Auxiliary definitions:],
    )

    $
      hp(NONE) = NONE, quad hp(RONLY) = Rd, quad hp(RW) = RW, quad quad NONE < Rd < RW \
      Adv(h, e) <=> cx(h) = Host or (exists e' != e. thick cx(h) = Enc(e')) \
      Keep(k) <=> k in {sharenone, sharero, invol, exit} \
      WFo(d, bot) "is false"
    $

    #t(
      [初期状態 $sigma_0$ は、すべての $e$, $h$ について次を満たす。],
      [The initial state $sigma_0$ satisfies, for every $e$ and $h$:],
    )

    $
      st(e) = INVALID, quad sh(e) = NONE, quad mt(e) = sm(e) = rn(e) = bot, quad ph(e) = IDLE, \
      cx(h) = Host, quad pm(e, h) = NONE, quad mm(e) = sn(e) = 0, \
      ls(e) = knone
    $

    == #(prefix + t(".2 遷移関係", ".2 Transition relation"))

    #t(
      [$sigma -> sigma'$ は、次の規則のどれかで $sigma'$ が $sigma$ から得られることである。プライムなしは $sigma$、プライムつきは $sigma'$ の値で、書かれていない値は変わらない。$h, h' in H$、$e in E$、$d in D$、$m_0 in M$、$m in M union {bot}$ は任意である。],
      [$sigma -> sigma'$ holds when $sigma'$ is obtained from $sigma$ by one of the rules below. Unprimed values are those of $sigma$ and primed ones those of $sigma'$; a value that is not mentioned is unchanged. $h, h' in H$, $e in E$, $d in D$, $m_0 in M$ and $m in M union {bot}$ are arbitrary.],
    )

    #rules(
      [Create],
      [$cx(h) = Host$, $st(e) = INVALID$],
      [$st'(e) = FRESH$, $sh'(e) = RW$, $mt'(e) = sm'(e) = m_0$, $forall h'. thick pm'(e, h') = NONE$, $mm'(e) = d$, $ls'(e) = knone$],
      [RunBegin],
      [$cx(h) = Host$, $st(e) = FRESH$],
      [$st'(e) = RUNNING$, $ph'(e) = VALIDATING$, $rn'(e) = h$, $cx'(h) = Sm(e)$],
      [ResumeBegin],
      [$cx(h) = Host$, $st(e) = STOPPED$, $ph(e) = IDLE$],
      [$st'(e) = RUNNING$, $ph'(e) = REVOKING$, $rn'(e) = h$, $cx'(h) = Sm(e)$],
      [RevokeStep],
      [$ph(e) = REVOKING$, $pm(e, h) != NONE$],
      [$pm'(e, h) = NONE$],
      [RevokeDone],
      [$ph(e) = REVOKING$, $forall h'. thick pm(e, h') = NONE$],
      [$ph'(e) = VALIDATING$],
      [ValidatePass],
      [$ph(e) = VALIDATING$, $rn(e) = h$, $sh(e) != RW or WFo(mm(e), mt(e))$],
      [$sh'(e) = NONE$, $mt'(e) = bot$, $ph'(e) = IDLE$, $cx'(h) = Enc(e)$, $pm'(e, h) = RW$],
      [ValidateFail],
      [$ph(e) = VALIDATING$, $rn(e) = h$, $sh(e) = RW$, $not WFo(mm(e), mt(e))$],
      [$st'(e) = DESTROYING$, $ph'(e) = IDLE$, $rn'(e) = bot$, $cx'(h) = Host$],
      [Stop$(s, m, k)$],
      [$cx(h) = Enc(e)$, $st(e) = RUNNING$],
      [$st'(e) = STOPPED$, $sh'(e) = s$, $mt'(e) = m$, $rn'(e) = bot$, $cx'(h) = Host$, $ls'(e) = k$, $sn'(e) = mm(e)$; \
        $s = NONE$: $pm'(e, h) = NONE$; \
        $s != NONE$: $forall h'. thick pm'(e, h') = hp(s)$; \
        $s = RW$: $sm'(e) = m$],
      [StopShare],
      [Stop$(s, m, k)$ #t("で", "with") $s = RW <=> m != bot$, $k = sharenone, sharero, sharerw$ #t("（", "(for ")$s = NONE, RONLY, RW$#t("）", ")")],
      [],
      [StopInvoluntary, Exit],
      [Stop$(NONE, bot, invol)$, Stop$(NONE, bot, exit)$],
      [],
      [DestroyBegin],
      [$cx(h) = Host$, $st(e) in {FRESH, STOPPED}$, $ph(e) = IDLE$],
      [$st'(e) = DESTROYING$],
      [DestroyZero],
      [$st(e) = DESTROYING$, $ph(e) = IDLE$],
      [$mm'(e) = 0$, $ph'(e) = ZEROED$],
      [DestroyFree],
      [$st(e) = DESTROYING$, $ph(e) = ZEROED$],
      [$st'(e) = INVALID$, $sh'(e) = NONE$, $mt'(e) = sm'(e) = bot$, $ph'(e) = IDLE$, $forall h'. thick pm'(e, h') = NONE$, $ls'(e) = knone$],
      [EncWrite],
      [$cx(h) = Enc(e)$, $pm(e, h) = RW$],
      [$mm'(e) = d$],
      [AdvWrite],
      [$Adv(h, e)$, $st(e) != INVALID$, $pm(e, h) = RW$],
      [$mm'(e) = d$],
    )


    #if full [
      #t(
        [Create はホストによる作成、RunBegin と ResumeBegin はホストによる実行と再開の要求である。SM は RevokeStep で各 hart の権限を回収し、RevokeDone で回収を終え、ValidatePass か ValidateFail で検証の結果に従う。Stop はエンクレーブ自身による停止（共有つき、割り込み、exit）、DestroyBegin、DestroyZero、DestroyFree は破棄、EncWrite と AdvWrite は、エンクレーブ、または敵対者（ホストか他のエンクレーブ）による書き込みである。],
        [Create is the creation by the host, and RunBegin and ResumeBegin are its requests to run and to resume. The SM revokes the permission of each hart with RevokeStep, ends the revocation with RevokeDone, and follows the result of the validation with ValidatePass or ValidateFail. Stop is a stop by the enclave itself (with a share, involuntary, or exit); DestroyBegin, DestroyZero and DestroyFree destroy the enclave; EncWrite and AdvWrite are writes by the enclave and by the adversary (the host or another enclave).],
      )
    ]

    #t(
      [到達可能な状態の集合 $Reach$ は、$sigma_0 in Reach$ と「$sigma in Reach$ かつ $sigma -> sigma'$ ならば $sigma' in Reach$」を満たす最小の集合である。],
      [The set $Reach$ of reachable states is the least set such that $sigma_0 in Reach$, and $sigma' in Reach$ whenever $sigma in Reach$ and $sigma -> sigma'$.],
    )

    == #(prefix + t(".3 帰納的不変条件", ".3 Inductive invariant"))

    #t(
      [$Inv(sigma)$ は、すべての $e in E$ と $h, h' in H$ について次の13条件が成り立つことである。],
      [$Inv(sigma)$ holds when the following 13 conditions hold for every $e in E$ and $h, h' in H$.],
    )

    #table(
      columns: (2fr, 15fr),
      table.header([*#t("条件", "Clause")*], [*#t("内容", "Statement")*]),
      ..inv-clauses,
    )

    #t(
      [下表の ID は証明図で使う略記である。各フィールドの保存補題は、名前の先頭の `inv_` を `step_preserves_` に替えると引ける。],
      [The IDs below abbreviate clauses in the proof figures. Replace the field prefix `inv_` with `step_preserves_` to find its preservation lemma.],
    )
    #table(
      columns: (2fr, 15fr),
      table.header([*ID*], [*#t("Rocq のフィールド", "Rocq field")*]),
      [L1a], [`inv_context_identifies_runner`],
      [L1b], [`inv_runner_phase_and_context`],
      [L2], [`inv_no_pmp_access_when_fresh`],
      [L3], [`inv_no_pmp_access_during_validation`],
      [L4], [`inv_exclusive_pmp_access_while_executing`],
      [L5], [`inv_nonowner_access_requires_share`],
      [L6], [`inv_no_access_after_interrupt_or_exit`],
      [L7], [`inv_zeroed_contents_without_write_share`],
      [L8a], [`inv_fresh_has_no_previous_stop`],
      [L8b], [`inv_write_share_pending_entry`],
      [L8c], [`inv_nonwritable_stop_excludes_write_share`],
      [L9], [`inv_write_share_metadata_matches_source`],
      [L10], [`inv_contents_match_stop_snapshot`],
    )

    #t([*定理*（`inv_init`, `inv_step`, `inv_reachable`）], [*Theorem* (`inv_init`, `inv_step`, `inv_reachable`)])

    $
      Inv(sigma_0), quad quad Inv(sigma) and sigma -> sigma' ==> Inv(sigma'), quad quad forall sigma in Reach. thick Inv(sigma)
    $

    == #(prefix + t(".4 状態の性質", ".4 State properties"))


    #if full {
      gloss(..state-gloss)
    }

    #t(
      [すべての $sigma in Reach$、$e in E$、$h in H$ について次が成り立つ。],
      [For every $sigma in Reach$, $e in E$ and $h in H$:],
    )

    #thms(..state-thms)

    == #(prefix + t(".5 遷移の性質", ".5 Step properties"))


    #if full {
      gloss(..step-gloss)
    }

    #t(
      [すべての $sigma in Reach$、$sigma -> sigma'$、$e in E$、$h in H$ について次が成り立つ。],
      [For every $sigma in Reach$, $sigma -> sigma'$, $e in E$ and $h in H$:],
    )

    #thms(..step-thms)

    #if regions [
    == #(prefix + t(".6 領域の配置（K1、K2）", ".6 Region placement (K1, K2)"))

    #t(
      [$A$（アドレス）は任意の型、$SMR subset.eq A$ は SM の領域である。配置 $rho$ は $epm, adm : E -> cal(P)(A)$ の組で、$Prot(e) = epm(e) union adm(e)$ と書く。$(sigma, rho) toR (sigma', rho')$ は次のどれかである。],
      [$A$ (addresses) is an arbitrary type, and $SMR subset.eq A$ is the region of the SM. A placement $rho$ is a pair $epm, adm : E -> cal(P)(A)$, with $Prot(e) = epm(e) union adm(e)$. $(sigma, rho) toR (sigma', rho')$ is one of the following.],
    )

    - #t([Create で], [a Create with]) $epm'(e) = R_e$, $adm'(e) = R_a$#t("。ただし", ", where") $R_e, R_a != emptyset$, $R_e inter R_a = emptyset$, $(R_e union R_a) inter SMR = emptyset$, $forall e_2 != e. thick (R_e union R_a) inter Prot(e_2) = emptyset$#t("。", ";")
    - #t([DestroyFree で], [a DestroyFree with]) $epm'(e) = adm'(e) = emptyset$#t("。", ";")
    - #t([それ以外の遷移 $sigma -> sigma'$ で], [any other step $sigma -> sigma'$ with]) $rho' = rho$#t(
        [（`step_cases_by_enclave_lifecycle`：到達可能な状態からの遷移は、Create、DestroyFree、または $st(e) = INVALID$ である $e$ の集合を変えない遷移のどれかである）。],
        [ (`step_cases_by_enclave_lifecycle`: a step from a reachable state is a Create, a DestroyFree, or a step that keeps the set of $e$ with $st(e) = INVALID$).],
      )

    #t(
      [$ReachR$ は、$(sigma_0, rho_0)$（$rho_0$ はすべて空）から $toR$ で到達できる組の集合である。hart $h$ でアドレス $a$ にマッチするエンクレーブ用エントリの権限の集合を次のように定める。],
      [$ReachR$ is the set of pairs reachable from $(sigma_0, rho_0)$ ($rho_0$ all empty) by $toR$. The set of permissions of the enclave entries of hart $h$ that match address $a$ is],
    )

    $
      MP(h, a) &= {EP(h, e) | a in epm(e)} union {pm(e, h) | a in adm(e)} \
      EP(h, e) &= cases(ALL & quad "if" thick cx(h) = Enc(e), NONE & quad "otherwise")
    $


    #if full {
      gloss(
        [K1], [`reachable_regions_disjoint`], t([各エンクレーブの EPM と ADM は、互いにも、SM とも、他のエンクレーブの領域とも交わらない], [the EPM and the ADM of an enclave meet neither each other, the SM, nor a region of another enclave]),
        [—], [`reachable_regions_empty_iff_invalid`], t([領域があるのは、エンクレーブが存在する間だけである], [the regions exist exactly while the enclave exists]),
        [K2], [`reachable_sm_excludes_enclave_entries`], t([SM の領域は、エンクレーブ用のどのエントリにもマッチしない], [the region of the SM is matched by no enclave entry]),
        [—], [`reachable_epm_entry_permission_unique`], t([EPM のページにマッチするのは、そのエンクレーブの EPM のエントリだけである], [a page of an EPM is matched only by the EPM entry of its enclave]),
        [—], [`reachable_adm_entry_permission_matches_pmp`], t([ADM のページに適用される権限は、エントリの優先順位によらず $pm(e, h)$ である], [the permission that applies to a page of an ADM is $pm(e, h)$, whatever the priority of the entries]),
      )
    }

    #t(
      [すべての $(sigma, rho) in ReachR$、$e, e_1, e_2 in E$、$h in H$、$a in A$ について次が成り立つ。],
      [For every $(sigma, rho) in ReachR$, $e, e_1, e_2 in E$, $h in H$ and $a in A$:],
    )

    #thms(
      [—], [$sigma in Reach$ #t([（したがって #(prefix + ".3")〜#(prefix + ".5") がすべて成り立つ）], [(so everything of #(prefix + ".3")–#(prefix + ".5") holds)])],
      [K1], [$epm(e) inter adm(e) = emptyset and Prot(e) inter SMR = emptyset and (e_1 != e_2 ==> Prot(e_1) inter Prot(e_2) = emptyset)$],
      [—], [$st(e) = INVALID <==> epm(e) = emptyset and adm(e) = emptyset$],
      [K2], [$a in SMR ==> MP(h, a) = emptyset$],
      [—], [$a in epm(e) ==> MP(h, a) = {EP(h, e)}$],
      [—], [$a in adm(e) ==> MP(h, a) = {pm(e, h)}$],
    )
    ]

    #t(
      [どの定理も公理に依存しない（`Print Assumptions` が "Closed under the global context" を返す）。],
      [No theorem depends on an axiom (`Print Assumptions` reports "Closed under the global context").],
    )
  ]
}
