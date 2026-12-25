#import "model.typ": doc
#import "rocq.typ": rocq-appendix

#show: doc.with(title: [ADM / Protected Sharing 形式モデル], lang: "ja")

博士論文第3章「Efficient Large-Scale Data Transfer Approach over the Trust Boundary」の設計を、状態遷移系として定式化したもの。特定の検証ツールには依存しない。TLA+ などへの機械可読な記述は、本書を仕様の原本として別途作成する。

- 1〜7節は*論文どおりの設計モデル*を記述する。
- 実装（`sm/src/`）がこのモデルと食い違う箇所は8節にまとめる。8節はコード読解で見つけた候補で、そのうち7項目の影響を10.3節の実装モデルで検査した。\#17, \#18 は、実装モデルの遷移をコードと照合して見つけた。実機での確認はしていない。

英語版：`MODEL.en.typ`（PDF は `MODEL.en.pdf`）。内容は同一で、節番号と ID も共通。

記法：`x'` は遷移後の値、`∀h` は全 hart、`⊥` は未定義、`[a, b)` は半開区間。

= 1. 範囲と前提

== 1.1 対象

- Security Monitor (SM) による ADM の保護と検証。
- 構成は `DEFAULT_NOPERM`（ADM は既定でホストからアクセス不可）に固定。
- エンクレーブは単一スレッド（`MAX_ENCL_THREADS = 1`）。

== 1.2 対象外

- `DEFAULT_READ` モード。
- ランタイム（RT）と eapp の内部。両者は「任意の共有状態・任意のメタデータで stop を呼びうる主体」として抽象化する。例外として、エンクレーブ側の ADM ライブラリによる領域の追加と削除は、検証関数との整合を検査する（10.4節）。
- ADM 内の動的確保（`adm_alloc.c`）。簡易的な malloc を借りたもので、動的確保の領域の中身（ブロックの大きさと空きリスト）は SM の検証が見ない。この領域はそういうものとして扱い、アロケータの動作は保証しない。保証を与えることは拡張の対象になる。
- DoS、物理攻撃、サイドチャネル（論文3.3節）。
- アテステーション、private memory（EPM）の保護そのもの（元の Keystone の性質として仮定）。

== 1.3 敵対者（論文3.3節）
敵対者は次を行える。

- ホスト文脈にある全 hart の制御。PMP が許す範囲での任意のメモリ読み書き。
- ホスト用 SBI（create / run / resume / destroy）の任意の順序・引数・hart からの発行。
- 悪意あるエンクレーブの起動。そのエンクレーブは任意の引数でエンクレーブ用 SBI（stop 系 / exit）を発行する。

== 1.4 仮定（モデルの外で成立を前提とするもの）
#table(
  columns: (2fr, 10fr),
  table.header([*ID*], [*仮定*]),
  [H1], [PMP はRISC-V 特権仕様どおりに動作する。S/U モードのアクセスは、マッチする最小番号のエントリの権限に従う],
  [H2], [SM のコードとデータは S/U モードから読み書きできない（最優先 PMP エントリ）],
  [H3], [全 hart への PMP 更新（IPI）は同期的である。更新要求は、対象の全 hart が適用を終えるまで戻らない],
  [H4], [全 hart が IPI の対象である。停止中で後から起動する hart も、起動時に正しい PMP 設定を得る],
  [H5], [SM 自身（M モード）の ADM アクセスは PMP に妨げられない],
  [H6], [PMP を経由しないメモリアクセス経路（DMA など）は存在しない],
  [H7], [エンクレーブ用 SBI の発行元エンクレーブは、SM が hart ごとに保持する文脈情報から正しく特定される],
  [H8], [SM が SBI の呼び出し元の指定したアドレスを読み書きするのは、呼び出し元の権限での PMP の検査を経る場合か、呼び出し元エンクレーブ自身の EPM の中か、SM が PMP 領域として登録した範囲の中（UTM と破棄する領域のゼロ化、EPM のハッシュ計算、ADM の検証）に限る],
)

H3・H4 は前提 K6（7.1節）と表裏であり、設計モデルでは仮定、実装検証では証明対象とする。H8 は `get_sealing_key` で成り立っていなかったので修正した（8節 \#15）。修正後のコードについては CBMC で確かめた（10.4節）。

= 2. 定数と集合

#table(
  columns: (2fr, 12fr),
  table.header([*名前*], [*定義*]),
  [`Harts`], [hart の有限集合（2個以上）],
  [`EIDs`], [エンクレーブ ID の有限集合],
  [`Perm`], [`{NONE, R, RW}`。順序 `NONE < R < RW`。実行権限 X は値域に含めない（X1）],
  [`Share`], [`{NONE, RONLY, RW}`],
  [`hostPerm(s)`], [`NONE → NONE`, `RONLY → R`, `RW → RW`],
  [`State`], [`{INVALID, FRESH, RUNNING, STOPPED, DESTROYING}`],
  [`Phase`], [`{IDLE, REVOKING, VALIDATING}`。resume / run の SM 内部進行],
  [`SLOT_MAX`], [16。データ領域数の上限],
  [`UID`], [非零の整数。0 は「未使用」],
  [`Type`], [`{BYTE, I16, I32, I64, ARR_*, STATIC_ARR_*, DYN_ALLOC}`（`*` は要素幅 1/2/4/8）],
  [`Meta`], [`UID` から `(type, size, offset)` への部分関数。定義域の大きさは `SLOT_MAX` 以下],
  [`Region`], [物理アドレスの半開区間 `[base, base + size)`],
)

= 3. 状態変数

== 3.1 SM が保持する状態（ホストから不可触）
#table(
  columns: (5fr, 4fr, 6fr),
  table.header([*変数*], [*型*], [*意味*]),
  [`state[e]`], [`State`], [エンクレーブのライフサイクル状態],
  [`share[e]`], [`Share`], [共有状態。ホストに与えた（与える）権限],
  [`meta[e]`], [`Meta`], [次回の検証で使う期待メタデータ],
  [`phase[e]`], [`Phase`], [run / resume の内部進行],
  [`runner[e]`], [`Harts ∪ {⊥}`], [e を実行中、または e の run / resume を処理中の hart],
  [`ctx[h]`], [`HOST`, `ENC(e)`, `SM(e)`], [hart h の文脈。`SM(e)` は e に対する SBI を処理中],
  [`epm[e]`, `utm[e]`, `adm[e]`], [`Region ∪ {⊥}`], [各領域の配置],
)

== 3.2 ハードウェア状態
#table(
  columns: (2fr, 2fr, 5fr),
  table.header([*変数*], [*型*], [*意味*]),
  [`pmp[h][e]`], [`Perm`], [hart h における e の ADM への S/U モード権限],
  [`mem[e]`], [ADM 内容（バイト列）], [e の ADM の内容],
)

== 3.3 ゴースト変数（性質を述べるための補助。実装には存在しない）
#table(
  columns: (2fr, 10fr),
  table.header([*変数*], [*意味*]),
  [`sentMeta[e]`], [直近に「正当な出所」から渡されたメタデータ。create の引数、または所有エンクレーブの stop(RW) の引数],
  [`snap[e]`], [直近の stop 時点の `mem[e]`],
  [`lastShare[e]`], [直近の停止の種類。共有つきの停止ではその共有状態、ほかに割込みによる停止、exit、作成直後（停止なし）を区別する],
)

= 4. 初期状態

```
∀e: state[e] = INVALID, share[e] = NONE, meta[e] = ∅, phase[e] = IDLE,
    runner[e] = ⊥, epm[e] = utm[e] = adm[e] = ⊥
∀h: ctx[h] = HOST
∀h, e: pmp[h][e] = NONE
```

= 5. 遷移

各遷移は「ガードが成立するとき、効果が原子的に起きる」ものとする。書かれていない変数は変化しない。

== 5.1 SM の操作

=== Create(h, e, R_epm, R_utm, R_adm, m0) — ホストが発行
#table(
  columns: (1fr, 6fr),
  [ガード], [`ctx[h] = HOST`、`state[e] = INVALID`、`NoOverlap(R_epm, R_adm)`（7.1節 K1）、PMP エントリに空きがある、`|dom(m0)| ≤ SLOT_MAX`],
  [効果], [`epm[e]' = R_epm`、`utm[e]' = R_utm`、`adm[e]' = R_adm`、`∀h': pmp[h'][e]' = NONE`、`share[e]' = RW`、`meta[e]' = m0`、`state[e]' = FRESH`、`sentMeta[e]' = m0`、`lastShare[e]' = ⊥`],
)

- `share = RW` は「ホストが ADM を初期化済みで、初回実行前に検証が必要」を表す。
- `m0` はホスト（敵対者）が与える。初期検証は「ADM が `m0` と整合する」ことだけを保証する。初期状態（`m0` と初期内容）が正しいかどうかは、エンクレーブが正しく起動したかをアテステーションで判断する範疇であり、本モデルの範囲外とする（論文3.6.4節）。
- ガードが不成立なら何も変化しない（K4）。

=== RunBegin(h, e) — ホストが発行
#table(
  columns: (1fr, 6fr),
  [ガード], [`ctx[h] = HOST`、`state[e] = FRESH`],
  [効果], [`state[e]' = RUNNING`、`ctx[h]' = SM(e)`、`runner[e]' = h`、`phase[e]' = VALIDATING`],
)

create 時点で全 hart の権限が NONE なので、回収段階を経ずに検証へ進む。

=== ResumeBegin(h, e) — ホストが発行
#table(
  columns: (1fr, 6fr),
  [ガード], [`ctx[h] = HOST`、`state[e] = STOPPED`、`phase[e] = IDLE`],
  [効果], [`state[e]' = RUNNING`、`ctx[h]' = SM(e)`、`runner[e]' = h`、`phase[e]' = REVOKING`],
)

=== RevokeStep(h', e) — SM 内部（IPI による各 hart での適用）
#table(
  columns: (1fr, 6fr),
  [ガード], [`phase[e] = REVOKING`、`pmp[h'][e] ≠ NONE`],
  [効果], [`pmp[h'][e]' = NONE`],
)

=== RevokeDone(e) — SM 内部
#table(
  columns: (1fr, 6fr),
  [ガード], [`phase[e] = REVOKING`、`∀h': pmp[h'][e] = NONE`],
  [効果], [`phase[e]' = VALIDATING`],
)

回収を hart ごとの段階に分けているのは、IPI 同期の途中状態（一部の hart だけ権限が残っている状態）で検証やエンクレーブ再開が始まらないことを性質として述べるため。

=== ValidatePass(e) — SM 内部
#table(
  columns: (1fr, 6fr),
  [ガード], [`phase[e] = VALIDATING`、かつ `share[e] ≠ RW` または `WF(mem[e], |adm[e]|, meta[e])`（6節）],
  [効果], [`share[e]' = NONE`、`meta[e]' = ∅`、続けて Enter],
)

*Enter*（ValidatePass の効果の一部）：`h = runner[e]` として `pmp[h][e]' = RW`、`ctx[h]' = ENC(e)`、`phase[e]' = IDLE`。

=== ValidateFail(e) — SM 内部
#table(
  columns: (1fr, 6fr),
  [ガード], [`phase[e] = VALIDATING`、`share[e] = RW`、`¬WF(mem[e], |adm[e]|, meta[e])`],
  [効果], [`ctx[runner[e]]' = HOST`、`runner[e]' = ⊥`、`phase[e]' = IDLE`、続けて DestroyBody(e)],
)

論文3.6.4節「SM は即座にエンクレーブを破棄する」に対応する。

=== StopShare(h, e, s, m) — 所有エンクレーブが発行（エッジコール）
#table(
  columns: (1fr, 6fr),
  [ガード], [`ctx[h] = ENC(e)`、`state[e] = RUNNING`、`s ∈ Share`、`s = RW ⇒ m ≠ ⊥ ∧ |dom(m)| ≤ SLOT_MAX`],
  [効果（共通）], [`state[e]' = STOPPED`、`share[e]' = s`、`ctx[h]' = HOST`、`runner[e]' = ⊥`、`snap[e]' = mem[e]`、`lastShare[e]' = s`],
  [効果（`s = NONE`）], [`pmp[h][e]' = NONE`、`meta[e]' = ∅`],
  [効果（`s = RONLY`）], [`∀h': pmp[h'][e]' = R`、`meta[e]' = ∅`],
  [効果（`s = RW`）], [`∀h': pmp[h'][e]' = RW`、`meta[e]' = m`、`sentMeta[e]' = m`],
)

- ガード不成立の呼び出し（値域外の `s`、`RW` でメタデータなし）は拒否され、状態は変化しない。
- 権限付与は原子的とする。付与の途中状態では呼び出し hart は SM 内にあり、エンクレーブは実行されていないため、段階に分けても性質に影響しない。
- 付与は全 hart が対象であり、他エンクレーブを実行中の hart も含む。共有は非信頼側への公開だからである（X2 は非共有時のみの性質）。

=== StopInvoluntary(h, e) — タイマ割込みなど、共有指定のない停止
#table(
  columns: (1fr, 6fr),
  [ガード], [`ctx[h] = ENC(e)`、`state[e] = RUNNING`],
  [効果], [StopShare(h, e, NONE, ⊥) と同じ],
)

=== Exit(h, e) — 所有エンクレーブが発行
#table(
  columns: (1fr, 6fr),
  [ガード], [`ctx[h] = ENC(e)`、`state[e] = RUNNING`],
  [効果], [StopShare(h, e, NONE, ⊥) と同じ],
)

=== Destroy(h, e) — ホストが発行
#table(
  columns: (1fr, 6fr),
  [ガード], [`ctx[h] = HOST`、`state[e] ∈ {FRESH, STOPPED}`、`phase[e] = IDLE`],
  [効果], [`state[e]' = DESTROYING`、続けて DestroyBody(e)],
)

*DestroyBody(e)*（この順序で実行）：

+ `mem[e]' = 0`（ADM と EPM をゼロ化）
+ `∀h': pmp[h'][e]` のエントリを解放。`adm[e]' = epm[e]' = utm[e]' = ⊥`（以後この物理領域はホストのもの）
+ `share[e]' = NONE`、`meta[e]' = ∅`、`state[e]' = INVALID`

== 5.2 所有エンクレーブの操作
#table(
  columns: (3fr, 6fr, 3fr),
  table.header([*遷移*], [*ガード*], [*効果*]),
  [EncRead(h, e)], [`ctx[h] = ENC(e)`、`pmp[h][e] ∈ {R, RW}`], [エンクレーブが `mem[e]` を読む],
  [EncWrite(h, e, v)], [`ctx[h] = ENC(e)`、`pmp[h][e] = RW`], [`mem[e]' = v`],
)

== 5.3 敵対者の操作
`ctx[h] = HOST`、または `ctx[h] = ENC(e2)` で `e2 ≠ e` のとき、h は e に対して敵対的とみなす。

#table(
  columns: (3fr, 6fr, 10fr),
  table.header([*遷移*], [*ガード*], [*効果*]),
  [AdvRead(h, e)], [h は e に対して敵対的、`pmp[h][e] ∈ {R, RW}`], [敵対者が `mem[e]` を読む],
  [AdvWrite(h, e, v)], [h は e に対して敵対的、`pmp[h][e] = RW`], [`mem[e]' = v`（任意の値）],
  [ホスト用 SBI], [`ctx[h] = HOST`], [5.1節の Create / RunBegin / ResumeBegin / Destroy を任意の引数で試行],
  [悪意エンクレーブ], [`ctx[h] = ENC(e2)`], [e2 について StopShare / Exit を任意の引数で試行],
)

= 6. 検証関数の仕様

論文は検証関数を一例として扱い、用途に応じて拡張できるものとする。この節の WF は、現在の実装が行う構造の検査の仕様である。データの意味に基づく検査は含まず、論文の今後の課題とする。このため、検証関数の検査（V1、V2）は上限つきの検査にとどめ、上限によらない証明は目標にしない。

SM の保証は、検証関数の中身によらない。SM が保証するのは、検証を必ず、ホストに割り込まれずに行うことと、再開時の内容が検証した時点の内容と同じであること（L3、L8、L9、E2）である。RW 共有後の内容はホストが書けたものであり、検証を通っても値は信頼しない。受理された内容が何を満たすかは検証関数しだいで、SM の保証には含めない。

== 6.1 ADM のデータ構造（論文3.6.3節）
ADM 先頭からのオフセットで位置を表す。`S` を ADM のサイズとする。

```
ADM ヘッダ（オフセット 0、大きさ HDR）
  n            : 有効なデータ領域の数
  free         : 次の領域ヘッダを置くオフセット（free_list）
  hoff[0..15]  : 各領域ヘッダへのオフセット
  uid[0..15]   : 各領域の UID

領域ヘッダ（オフセット hoff[i]、大きさ RHDR）
  type         : 領域の型
  doff         : データ本体へのオフセット
  dsize        : データ本体の大きさ（バイト）
```

領域 i について `H_i = [hoff[i], hoff[i] + RHDR)`（ヘッダ）、`D_i = [doff_i, doff_i + dsize_i)`（データ本体）と書く。算術はすべて数学的整数で行う（桁あふれによる回り込みを許さない）。

== 6.2 構造述語 WF(mem, S, meta)
次のすべてが成り立つこと。

#table(
  columns: (2fr, 11fr),
  table.header([*ID*], [*条件*]),
  [W1], [`n ≤ SLOT_MAX`],
  [W2], [`uid[0..n-1]` は互いに異なり、いずれも非零で、集合として `dom(meta)` に等しい（領域数と識別子の一致）],
  [W3], [`∀i < n`: `HDR ≤ hoff[i]` かつ `hoff[i] + RHDR ≤ S`],
  [W4], [`∀i < n`: `doff_i + dsize_i ≤ S`],
  [W5], [`hoff[0] < hoff[1] < … < hoff[n-1]`],
  [W6], [ADM ヘッダ `[0, HDR)`、すべての `H_i`、すべての `D_i` は互いに重ならない],
  [W7], [`∀i < n`: `type_i = meta[uid[i]].type`],
  [W8], [`∀i < n`: `doff_i = meta[uid[i]].offset`],
  [W9], [`∀i < n`: `SizeOK(type_i, dsize_i, meta[uid[i]].size)`],
  [W10], [`∀i < n`: `doff_i = hoff[i] + RHDR`（データ本体は領域ヘッダの直後）],
  [W11], [`HDR ≤ free` かつ `∀i < n`: `doff_i + dsize_i ≤ free`],
  [W12], [`free` と、すべての `hoff[i]`（`i < n`）は 8 の倍数],
)

`SizeOK(t, d, s)`：
#table(
  columns: (5fr, 3fr),
  table.header([*型*], [*条件*]),
  [BYTE / I16 / I32 / I64], [`d = 1 / 2 / 4 / 8`],
  [STATIC_ARR_w（w = 1, 2, 4, 8）], [`d = s × w`],
  [ARR_w（可変長配列）], [制約なし（W4・W6 の範囲検査のみ）],
  [DYN_ALLOC], [`d = s`],
)

可変長配列は、エンクレーブがデータの大きさを問わないときに選ぶ型であり、`dsize` を期待値と照合しないのは意図された設計である。この型では「数・型・オフセット」と範囲（W4・W6）だけが検証される。

W5・W6・W10 から、領域は添字の順に並ぶ（`doff_i + dsize_i ≤ hoff[i+1]`）。W8 と W10 により、領域ヘッダの位置も `meta` で決まる。W10〜W12 は、エンクレーブ側のライブラリが領域の追加と削除で前提にする配置である（8節 \#16）。`free` の上限は課さない。ADM がほぼ満杯のとき、ライブラリは `free` を S より大きくする。

== 6.3 検証関数に対する要求

- *安全性（V1）*：任意の `mem`、任意の `meta`、任意の `S > 0` に対し、検証関数は `[0, S)` の外を読まず、何も書かず、桁あふれを起こさず、停止する。SM が M モードで非信頼の内容を読むための要求であり、検証関数を差し替えても必要である。
- *仕様との一致（V2）*：サンプルの検証関数が成功を返す ⇒ `WF(mem, S, meta)`。サンプルが自分の仕様どおりに判定することの確認であり、SM の保証の前提ではない。

= 7. 性質

この節は、モデルについて述べることを4つに分ける。証明の目標は機密性（E1）と完全性（E2）であり、他はそこに至るための前提か、途中で示す事実である。

#table(
  columns: (3fr, 9fr, 6fr, 3fr),
  table.header([*分類*], [*意味*], [*証明での扱い*], [*ID*]),
  [仮定（7.1節）], [モデルの外で成り立つとするもの。ハードウェアと、ADM の導入より前から Keystone が満たすべきこと], [証明しない。前提として使う], [H1〜H8、K1〜K6],
  [設計要件（7.2節）], [SM の各操作がどう動くかという決定事項。5節の遷移規則がこれを定める], [証明しない。モデルの定義である], [R1〜R9],
  [中間の性質（7.3節）], [E1・E2 を導くために、到達可能なすべての状態について示す必要がある事実], [仮定と設計要件から証明する], [L1〜L10],
  [最終的な性質（7.4節）], [機密性と完全性], [中間の性質から証明する], [E1、E2],
)

設計要件は操作1つについての決定であり、中間の性質と最終的な性質は、操作をどんな順序で、どの hart から行っても成り立つという全体についての主張である（複数の hart からの同時発行を含む）。したがって、設計要件を決めただけでは性質は従わず、証明が要る。

7.5節には、設計要件から従うが E1・E2 の導出には使わない性質（X1〜X4）を、7.6節には検証関数についての性質（V1、V2）を置く。ID は証明の流れの順に振ってある。対応する TLA+ の性質名と Rocq の定理名は7.7節に示す。

== 7.1 仮定

環境についての仮定は 1.4節の H1〜H8 である。これに加えて、次を Keystone 本体に対する前提とする。どれも ADM の導入より前から Keystone が満たすべき性質であり、ADM の安全性の証明では前提として使う。

#table(
  columns: (2fr, 4fr, 12fr),
  table.header([*ID*], [*前提*], [*内容*]),
  [K1], [保護領域は重ならない], [`NoOverlap`：`adm[e]` は SM 領域、`epm[e]`、`utm[e]`、および `e2 ≠ e` の `epm[e2]`・`adm[e2]` と交わらない],
  [K2], [エントリの優先度順序], [SM のエントリ < 各エンクレーブの EPM・ADM のエントリ < UTM / ホストOS のエントリ（番号が小さいほど高優先）],
  [K3], [実効保護範囲は指定どおり], [各エントリがマッチするアドレス集合は、その領域にちょうど一致する。TOR の下限に使うアドレスレジスタの書き換えが、他エントリのマッチ範囲を変えない],
  [K4], [失敗時に途中状態を残さない], [Create が失敗したとき、全変数が呼び出し前と等しい],
  [K5], [SBI の発行元制約], [StopShare / StopInvoluntary / Exit は `ctx[h] = ENC(e)` の hart からのみ、かつ対象は自分自身。Create / RunBegin / ResumeBegin / Destroy は `ctx[h] = HOST` からのみ（H7 の帰結）],
  [K6], [IPI 同期の完了性], [全 hart への PMP 更新は、要求が戻った時点ですべての hart に適用されている。後から起動する hart も含む（H3・H4）],
)

K1〜K3 から、5節の抽象的な権限 `pmp[h][e]` は物理アドレスに対する実効権限と一致する。

- *private memory の隔離*：e の private memory の各ページについて、e を実行していない hart では、マッチするエントリが e の EPM エントリ（権限なし）だけである。ADM の共有が他エンクレーブの private memory を露出することはない。
- *ADM 権限の忠実性*：e の ADM の各ページについて、マッチするエントリの権限がちょうど `pmp[h][e]` である。これにより、7.3節と7.4節の性質は抽象的な `pmp[h][e]` から物理アドレスに持ち上がる。

K1 が要るのは、ADM のエントリが他エンクレーブの private memory のエントリより高優先になりうるためである。重なりを許すと、悪意あるエンクレーブが自分の ADM を共有することで他者の private memory を露出できる。

これらの前提が実際に成り立つかは、10節で別に確認している（K1・K2 と上の2つの帰結は TLA+ と Rocq、K1〜K4 の実装は CBMC、K6 は実装モデル）。確認の結果は ADM の安全性の証明の一部ではなく、前提の裏付けである。

次は安全性に関わらないので、対象外とし、ID を付けない。

- *領域確保の柔軟性*（NAPOT 条件に依存しない）：ページ境界に整列した任意の `base` と、ページサイズの倍数である任意の `size > 0` で Create のガードを満たせる。

== 7.2 設計要件

SM の各操作についての決定事項である。5節の遷移規則がこれを定める。「由来」は、その要件が元の Keystone にあるものか、ADM の導入で加えたものかを示す。

#table(
  columns: (2fr, 4fr, 13fr, 3fr),
  table.header([*ID*], [*操作*], [*要件*], [*由来*]),
  [R1], [作成（Create）], [ADM の権限を全 hart で NONE にする。共有状態を RW、メタデータを作成時の引数とし、初回実行で検証されるようにする], [ADM],
  [R2], [実行・再開の要求（RunBegin、ResumeBegin）], [FRESH または STOPPED のエンクレーブに対して、ホストだけが発行できる。発行した hart を実行 hart として記録し、SM の処理に入る。実行は検証へ、再開は回収へ進む], [Keystone、ADM],
  [R3], [回収（RevokeStep、RevokeDone）], [全 hart の ADM の権限を NONE にし、すべて NONE になってから検証へ進む], [ADM],
  [R4], [検証と進入（ValidatePass）], [検証の段階でだけ進入する。共有状態が RW なら、内容が SM の持つメタデータに対する検証を通ったときに限る。進入時に共有状態を NONE、メタデータを空にし、実行 hart にだけ RW を付与する。内容は変えない], [ADM],
  [R5], [検証の失敗（ValidateFail）], [進入せず、エンクレーブを破棄する], [ADM],
  [R6], [停止（StopShare、StopInvoluntary、Exit）], [実行中のエンクレーブ自身だけが発行できる。共有状態とメタデータを引数で置き換える。共有なしなら実行 hart の権限を NONE にし、共有ありなら全 hart に `hostPerm(share)` を付与する。RW 共有にはメタデータを必須とする。割込みによる停止と exit は共有なしとする], [Keystone、ADM],
  [R7], [破棄（Destroy）], [FRESH または STOPPED のエンクレーブに対して、ホストだけが開始できる。ADM をゼロ化してから解放する。解放時に共有状態、メタデータ、全 hart の権限を消す], [Keystone、ADM],
  [R8], [共有状態の変更], [共有状態とメタデータを変えるのは R1、R4、R6、R7 の操作だけである], [ADM],
  [R9], [権限の種類], [ADM に付与する権限は NONE、R、RW のどれかで、実行権限を含まない], [ADM],
)

== 7.3 中間の性質

E1・E2 の証明が使う事実である。到達可能なすべての状態について成り立つことを、仮定と設計要件から示す。番号は依存の順で、ある性質の証明は自分より前の性質だけを使う。「使う性質」は、その事実を（直接、または他の中間の性質の証明を通じて）必要とする最終的な性質である。

#table(
  columns: (2fr, 5fr, 11fr, 2fr),
  table.header([*ID*], [*主張*], [*形式的な記述*], [*使う性質*]),
  [L1], [実行中・進入中の hart は、そのエンクレーブの実行 hart である], [`ctx[h] ∈ {ENC(e), SM(e)} ⇒ runner[e] = h ∧ state[e] = RUNNING`。`ctx[h] = ENC(e)` なら `phase[e] = IDLE`], [E1、E2],
  [L2], [作成直後、どの hart も ADM にアクセスできない], [`state[e] = FRESH ⇒ ∀h: pmp[h][e] = NONE`], [E1、E2],
  [L3], [検証中は、どの hart も ADM にアクセスできない（SM だけがアクセスする）], [`phase[e] = VALIDATING ⇒ ∀h: pmp[h][e] = NONE`], [E1、E2],
  [L4], [実行中、ADM にアクセスできるのは実行 hart だけ], [`ctx[h] = ENC(e) ⇒ pmp[h][e] = RW ∧ ∀h2 ≠ h: pmp[h2][e] = NONE`], [E1、E2],
  [L5], [所有者以外の権限は、エンクレーブが明示した共有状態を超えない], [`ctx[h] ≠ ENC(e) ∧ adm[e] ≠ ⊥ ⇒ pmp[h][e] ≤ hostPerm(share[e])`], [E1、E2],
  [L6], [共有を指定しない停止では、ホストに権限が渡らない], [`state[e] = STOPPED ∧ lastShare[e] ∈ {割込み, exit} ⇒ share[e] = NONE ∧ ∀h: pmp[h][e] = NONE`], [E1],
  [L7], [破棄時、ADM の内容はホストに返る前に消去される], [`phase[e] = ZEROED ∧ share[e] ≠ RW ⇒ mem[e] = 0`], [E1],
  [L8], [作成の後と、書き込みを許す停止の後は、エンクレーブに入るまで検証待ちである], [e が FRESH、STOPPED、または実行・再開の処理中で、直近の停止が書き込みを許さないものでなければ（作成直後を含む）、`share[e] = RW`], [E2],
  [L9], [検証には、正当な出所から直近に渡されたメタデータが使われる], [`share[e] = RW ∧ state[e] ≠ INVALID ⇒ meta[e] = sentMeta[e]`], [E2],
  [L10], [書き込みを許していなければ、内容は停止時のままである], [e が STOPPED または再開の処理中で、直近の停止が書き込みを許さないものなら、`mem[e] = snap[e]`], [E2],
)

L3 は「回収 → 検証 → 付与」の順序を不変条件として表したものである。

L7 は、解放（領域をホストに公開する操作）の時点で、エンクレーブの内容が残っていないことを述べる。RW 共有のまま破棄されると、ゼロ化から解放までの間にホストが書き込めるので、「解放時に必ず `mem[e] = 0`」という形は成り立たない（TLC で反例を確認）。そのとき残るのはホスト自身が書いた内容である。ゼロ化の後にエンクレーブは実行されない（L1）。

L8 は、ホストが書けた可能性があるときに検証が省かれないことを保証する。`share[e] = RW` であれば、SM は検証を通った内容でしか進入させない（R4）。共有状態を変えられるのは正当な操作だけ（R8）なので、ホストは RW を他の値に変えて検証を省かせることができない。

== 7.4 最終的な性質

#table(
  columns: (2fr, 8fr, 13fr, 2fr),
  table.header([*ID*], [*主張*], [*形式的な記述*], [*導出元*]),
  [E1 機密性], [所有者以外の hart が ADM に権限を持つのは、エンクレーブが共有した範囲に限る], [到達可能なすべての状態で次が成り立つ。(1) 所有者以外の権限は共有状態を超えない（L5）。(2) 実行中は、実行 hart 以外に権限がない（L4）。(3) 共有を指定しない停止の後は、共有状態は NONE で、どの hart にも権限がない（L6）。(4) 破棄でゼロ化した後は、RW 共有中でなければ内容はゼロである（L7）。また、エンクレーブに入る遷移は、どの hart も権限を持たないときにだけ起きる（L3）], [L1〜L7],
  [E2 完全性], [エンクレーブが読む ADM 内容は、自分が残した内容か、SM が検証した内容である], [エンクレーブに入る遷移は `mem[e]` を変えず、その時点で次のどちらかが成り立つ。(a) 直近の停止が書き込みを許さないもので、`mem[e] = snap[e]`（停止時の内容のまま）。(b) それ以外のすべての場合（初回実行と RW 共有の後）で、`mem[e]` は SM が検証関数を `sentMeta[e]` で適用して受理した内容である], [L1〜L5、L8〜L10],
)

E1 は権限について述べ、内容についての補助変数を使わない。「共有していないときは、実行中の hart 以外に権限がない」は (1) と (2) から従う。

E2 の要点は、(a) と (b) で場合が尽きることである。「書き込みを許したのに、検証されずに入る」場合がないことは L8 による。

E2 は、検証を通った内容が正しいとは主張しない。RW 共有後の内容はホストが書けたものであり、受理された内容が何を満たすかは検証関数による。サンプルの検証関数が確かめるのは構造（数・型・サイズ・オフセット）だけで、データ本体の値の正しさは含まない（V2、論文3.8.2節）。検証に失敗したエンクレーブがその後どう扱われるか（X3）は、E2 に含めない。

== 7.5 設計要件から従うその他の性質

次の性質は、E1・E2 の導出には使わない。設計モデルでは証明せず、実装モデル（10.3節）で、設計要件が実装で守られていることの確認として検査する。

#table(
  columns: (2fr, 5fr, 11fr, 3fr),
  table.header([*ID*], [*主張*], [*形式的な記述*], [*関係*]),
  [X1], [ADM に実行権限は付かない], [どの hart の ADM 用 PMP エントリも常に X = 0。モデルでは、権限の値域に X がない], [R9],
  [X2], [非共有時、他エンクレーブは ADM にアクセスできない], [`share[e] = NONE ∧ pmp[h][e] ≠ NONE ⇒ ctx[h] = ENC(e)`], [L5 の帰結],
  [X3], [検証失敗後は破棄中または解放済みで、再実行されない], [検証に失敗した e について `state[e] ∈ {DESTROYING, INVALID} ∧ ∀h: ctx[h] ≠ ENC(e)`（同じ ID で Create し直すまで）。弱い形は後半だけを述べる], [R5],
  [X4], [1つのエンクレーブを破棄する hart は高々1つである], [e の破棄の処理中である hart は高々1つ], [R7],
)

== 7.6 検証関数

#table(
  columns: (2fr, 5fr, 12fr, 2fr),
  table.header([*ID*], [*主張*], [*位置付け*], [*論文*]),
  [V1], [検証関数は安全である], [SM 自身の安全であり、どの検証関数にも課す（6.3節）。モデルは、検証が内容を変えず、SM の外に影響しないことを前提にしている], [3.8.3],
  [V2], [サンプルの検証関数は、仕様 WF どおりに判定する], [サンプルについての確認である（6.3節）。7.3節と7.4節の証明は WF の中身を使わない], [3.6.4],
)

== 7.7 TLA+ と Rocq の名前との対応

最初の表は文書 ID、旧 ID と TLA+ または実装検査との対応を示す。続く表は同じ文書 ID から Rocq の定理を引くためのものである。

#table(
  columns: (2fr, 3fr, 12fr),
  table.header([*ID*], [*以前の ID*], [*TLA+ の名前・実装検査*]),
  [K1], [C1], [`K1_RegionsDisjoint`（`ADMRegions`）],
  [K2], [C2], [`K2_SMNotShadowed`（`ADMRegions`）],
  [K3], [C3], [—（CBMC の `pmp_regions.c`）],
  [K4], [C5], [—（CBMC の `pmp_regions.c`、`h8.c` の `TABLE`）],
  [K5], [D1], [—（遷移のガードとして置く）],
  [K6], [D4], [—（実装モデルは、これを仮定せずに検査する）],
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
  [E1], [E1, A4], [`E1_Confidentiality`、`E1_RevokedBeforeEnter`],
  [E2], [E2], [`E2_Integrity`],
  [X1], [A5], [—（権限の値域による）],
  [X2], [A6], [`X2_IsolatedWhenNotShared`（実装モデル）],
  [X3], [B3], [`X3_FailClosed`、`X3_NeverRunsAgain`（実装モデル）],
  [X4], [D3], [`X4_SingleDestroyer`（実装モデル）],
  [V1], [B7], [—（CBMC の `v1.c`）],
  [V2], [B6], [—（CBMC の `v2.c`）],
  [—], [C4], [領域確保の柔軟性。検査の対象から外した],
  [—], [D3], [任意の順序で成り立つこと（7節の冒頭）],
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

以前の版にあって、いまはない性質は次のとおり。A6 と B3 は X2、X3 として実装モデルに残した。A7（共有状態の変更元）は設計要件 R8 そのものである。D2(c) などの状態の整合は、E1・E2 に使わないので外した。E1 の以前の形（補助変数 `secret` による、内容についての形）と B1（補助変数 `dirty` による形）は、権限の形の E1 と L8 に置き換えた。

= 8. 論文と実装の差分

コード読解で見つけた候補である。\#1, \#5, \#6, \#7, \#11, \#12, \#13 は、10.3節の実装モデルで7節の性質に対する影響を検査した。\#17, \#18 は、実装モデルの遷移をコードと照合して見つけた（10.3節）。その他はモデル化の範囲外か、コードレベルで扱う項目である。\#2〜\#4 と \#16 は、サンプルの検証関数とエンクレーブ側のライブラリの問題であり、SM の仕組みの保証（7.3〜7.5節の性質）を破るものではない。

\#1〜\#7, \#11〜\#18 は修正済みである（\#16 のライブラリとランタイム以外は `sm/src/`）。\#17 は、失敗経路でも eid を返す前にエンクレーブ表を初期化するようにした（`enclave.c` の `clear_enclave_metadata`。破棄と共通）。\#18 は、エンクレーブ用のトラップハンドラが HSM 拡張の呼び出しを OpenSBI に渡さず、`SBI_ERR_DENIED` を返すようにした（`sbi_trap_hack.c`）。\#16 は、WF に W10〜W12 を加えて SM で検査し（`adm.c`）、ライブラリとランタイムを直した（`sdk/src/edge/adm.c`、`runtime/call/syscall.c`）。領域の削除は、他の領域を動かさない方式に変えた。\#15 は、2つのバッファが呼び出し元エンクレーブの EPM の中にあることを確かめ、識別子の長さを 1024 バイトまでに制限した（`enclave.c`）。\#14 は10.4節の CBMC による検査に基づいて `pmp.c` を修正した。\#2〜\#4 は10.4節の CBMC による検査に基づいて `adm.c` を修正した。\#1, \#5 は10.3節の `FixValidateFail`、`FixStaleMeta` の方式で修正した（`enclave.c`）。\#6, \#11, \#12 は、`stop_enclave_with_share` で引数と状態を先に検査し、`destroy_enclave` のガードを FRESH / STOPPED に限った。\#7, \#13 は10.3節の `FixHartRestart`（`init_resend`）、`FixNonRetSuspend`、`FixStopping` の方式で修正した（`pmp.c`、`ipi.c`、`sm.c`、`enclave.c`）。\#7 の送り直しは、最初の修正に競合が残っていたので直した（10.3節）。表の「実装」欄は修正前の記述である。

#table(
  columns: (1fr, 3fr, 6fr, 8fr, 7fr),
  table.header([*\#*], [*関係する性質*], [*設計モデル*], [*実装*], [*場所*]),
  [1], [X3], [検証失敗でエンクレーブを破棄], [エラーを返すだけ。`state = RUNNING`・`n_thread = 1` のまま残る。この状態では resume（`n_thread < MAX_ENCL_THREADS` が偽）も destroy（`state <= STOPPED` が偽）も受理されないため、実行はされないが、ゼロ化と PMP エントリ解放も行われない], [`enclave.c` `run_enclave`, `resume_enclave`],
  [2], [V2 (W2)], [領域数と UID 集合が `meta` と一致], [ADM 側の `data_n` 個だけを走査する。`meta` にある領域が ADM に無くても成功する。UID の重複も検査しない], [`adm.c` `validate_adm_regions`],
  [3], [V2 (W7)], [領域ヘッダの `type` を `meta` と照合], [領域ヘッダの `type` フィールドは読まれない。サイズ検査には `meta` 側の型を使う], [同上],
  [4], [V2 (W3, W4, W6), V1], [桁あふれなしの範囲検査、ヘッダとデータ本体の非重複], [`data->offset + data->size` に桁あふれ検査がない。データ本体が ADM ヘッダや領域ヘッダと重なる配置を排除しない。最後の領域には後続との重なり検査がない。CBMC ではさらに、領域ヘッダ同士・領域ヘッダと ADM ヘッダの重なりと、`meta` の大きさ × 要素幅の桁あふれを見つけた（10.4節）], [同上],
  [5], [L9, E2], [stop のたびに `meta` を置き換え、`RW` 以外では空にする], [先頭 `count` 個だけ上書きし、残りは以前の値のまま。`NONE` / `RONLY` でメタデータを渡すと保存され、resume でも消去されない], [`enclave.c` `stop_enclave_with_share`],
  [6], [R6], [値域外の `s` は拒否], [`share_type` を検査せずに格納する（`DEFAULT_NOPERM` では後段で `NONE` に補正される）。`state ≠ RUNNING` でも `share` を更新してから失敗を返す], [同上、`context_switch_to_host`],
  [7], [K6 (H4)], [全 hart が同期対象], [IPI の対象は、その時点で interruptible な hart（STARTED または SUSPENDED）の集合。加えて、HSM の hart_stop / hart_start で再起動した hart は、OpenSBI の warm boot から `sm_init(false)` → `pmp_init()` を通り、SM と OS の領域だけで PMP を初期化する。既存エンクレーブのエントリは設定されない。非保持型サスペンドから復帰した hart は `init_warm_resume` を通り、`sbi_hart_pmp_configure` がルートドメインの「全メモリ」領域を SM のどのエントリよりも高い優先度で設定する。`final_init` は呼ばれない], [`ipi.c` `send_and_sync_pmp_ipi`, `sm.c` `sm_init`, OpenSBI 1.1 `sbi_hsm_hart_interruptible_mask`, `init_warm_startup`, `init_warm_resume`],
  [8], [6.1], [ADM ヘッダに ADM サイズを持つ], [SM 側の `AdmHeader` にサイズのフィールドはなく、`free_list` がある。サイズは PMP 領域情報から得る], [`adm.h`],
  [9], [範囲], [`DEFAULT_NOPERM` 固定], [`create_args.adm_protection` で `DEFAULT_READ` を選べる。実装検証では `DEFAULT_NOPERM` を前提条件とする], [`enclave.c` `create_enclave`],
  [10], [領域確保の柔軟性], [—], [領域の `base` と `size` はページ（4 KiB）粒度に限る。TOR 自体の 4 バイト粒度より粗い], [`pmp.c` `pmp_region_init`],
  [11], [X4, E1], [Destroy のガードは `state ∈ {FRESH, STOPPED}`], [ガードは `state >= 0 ∧ state <= STOPPED` で、`DESTROYING`（= 0）と `ALLOCATED` も通る。破棄処理中に別 hart から同じ ID への destroy が受理されうる（元の Keystone 由来）], [`enclave.c` `destroy_enclave`, `ENCLAVE_EXISTS`],
  [12], [L1, L4, L7, E1], [値域外の引数は、状態を変えずに拒否], [`type_info == NULL` かつ `share_type == RW` の検査が、`n_thread` を減らして `state = STOPPED` にした後にある。この場合はホストへ切り替えずにエラーを返すため、エンクレーブは実行を続けるが、SM 上は `STOPPED`・`n_thread = 0` になる（実装モデルを作る際のコード読解で見つけた）], [`enclave.c` `stop_enclave_with_share`],
  [13], [L2〜L7, L10, E1, E2, X2], [停止は原子的。STOPPED になった時点で PMP の切り替えは完了している], [`stop_enclave_with_share`、`stop_enclave`、`exit_enclave` は、ロック内で `state = STOPPED` にしてロックを外し、その後で `context_switch_to_host` を呼ぶ。この関数は、その時点の `share` を読んで `pmp_set_global` / `pmp_set_keystone` を行い、`threads[0]` のレジスタ文脈を入れ替える。ロックを外してから切り替えが終わるまでの間に、別の hart からの resume / destroy が受理される（実装モデルの検査で見つけた。ロックの外で切り替える構造は元の Keystone に由来する）], [`enclave.c` `stop_enclave_with_share`, `stop_enclave`, `exit_enclave`, `context_switch_to_host`],
  [14], [K2, K3], [ADM・EPM のエントリは SM と OS のエントリの間にあり、他の領域とエントリを共有しない], [UTM（`PMP_PRI_BOTTOM`）は OS 領域と最下位のレジスタを共有する。UTM を解放すると `reg_bitmap` のそのビットが消え、以後 `PMP_PRI_ANY` の割り当て（EPM・ADM）がレジスタ1〜6を使い切ると、最下位のレジスタを受け取る。その領域のエントリは、ホストへの切り替えのたびに OS 領域（全メモリ・全権限）で上書きされる。ホストがエンクレーブの作成と破棄を繰り返すだけで起きる（CBMC の検査で見つけた。元の Keystone に由来する）], [`pmp.c` `get_free_reg_idx`, `get_conseq_free_reg_idx`, `pmp_region_free_atomic`],
  [15], [H8（E1, E2 の前提）], [SM が読み書きするのは、呼び出し元がアクセスできるメモリだけ], [`get_sealing_key` は、エンクレーブが渡した2つの物理アドレス（鍵の書き込み先、識別子の読み出し元）を M モードでそのまま使い、範囲を検査しない。識別子の長さにも上限がなく、SM のスタック上の可変長配列の大きさになる。悪意あるエンクレーブは、任意の物理アドレスを鍵と署名（192 バイト）で上書きできる。また、1 バイトの識別子として読ませて導出された鍵を、自分で用意した 256 通りの値の鍵と比べれば、任意の物理アドレスの内容（他のエンクレーブの EPM・ADM、SM の秘密鍵）を読める（コード読解で見つけた。元の Keystone に由来する。EPM の外への書き込みは、UTM を書き込み先にして QEMU で確かめた（10.5節）。読み出しは実行していない）], [`enclave.c` `get_sealing_key`, `sm.c` `sm_derive_sealing_key`],
  [16], [V2],[検証を通った ADM は、エンクレーブ側のライブラリで安全に扱える], [検証（W1〜W9）は、領域ヘッダとデータ本体の位置関係、領域の並び順、`free_list` を制約しない。ライブラリはこれらを信頼する。RW 共有中にホストが書き換えると、検証を通ったまま、再開後の領域の追加・削除が ADM の外を書く（`adm_setup_new_hdr` と `adm_remove_region` で大きさの計算が負に回り込む）。ランタイムは syscall の委譲のたびに領域を削除して追加する。ライブラリ自体にも誤りがあった。`adm_remove_region` は、最後以外の領域を消したとき後続の領域ヘッダの `offset` を更新しない。ホストが何もしなくてもデータの位置がずれ、次の検証が失敗する。`adm_reset` は `free_list` にオフセットでなくアドレスを書く（コード読解で見つけ、削除の誤りは単体テストと QEMU で確認した）。`adm_gen_type_info` とランタイムは、固定長配列のメタデータの大きさに、要素数でなくバイト数を入れる（CBMC の検査で見つけた）], [`sdk/src/edge/adm.c`, `runtime/call/syscall.c`, `sm/src/adm.c` `validate_adm_regions`],
  [17], [K4], [Create が失敗したとき、全変数が呼び出し前と等しい], [`create_enclave` の失敗経路は、PMP 領域を解放して eid を返すが、エンクレーブ表に書いた領域の種類と ADM の設定（`regions[]`、`adm_default_protection`、`type_info`）を元に戻さない。`regions[2]` と ADM の設定は、ADM のあるエンクレーブを作るときだけ書く。そのため、同じ eid で次に ADM のないエンクレーブを作ると前の値が残り、SM は解放済みの PMP 領域をそのエンクレーブの ADM として扱う（実装モデルとの照合で見つけた。元の Keystone の失敗経路も表を戻さないが、どの作成も同じ `regions[0]`・`regions[1]` を書き直すので、古い値は使われない）], [`enclave.c` `create_enclave`],
  [18], [範囲（10.3節のモデルの前提）], [hart の停止・起動・サスペンドはホストが行う], [エンクレーブ文脈の ecall は、Keystone 以外の拡張も OpenSBI のディスパッチャに渡る。エンクレーブが HSM の hart_stop で自分の hart を止めると、SM の hart ごとの文脈（`cpus[]`）はエンクレーブのまま残り、エンクレーブも RUNNING のまま残る。ホストがその hart を再起動すると、その hart からの SBI 呼び出しはそのエンクレーブからの呼び出しとして扱われる。呼び出せるのはそのエンクレーブ自身（ランタイム）だけで、影響はそのエンクレーブにとどまると考えるが、確かめていない（実装モデルとの照合で見つけた。元の Keystone に由来する）], [`sbi_trap_hack.c` `sbi_trap_handler_keystone_enclave`, `cpu.c`],
)

= 9. モデルと実装の対応

#table(
  columns: (10fr, 12fr, 6fr),
  table.header([*モデルの遷移*], [*実装の関数*], [*ファイル*]),
  [Create], [`create_enclave`、`is_create_args_valid`（失敗時は `clear_enclave_metadata` で表を戻す）], [`sm/src/enclave.c`],
  [RunBegin、ValidatePass / ValidateFail（初回）], [`run_enclave`], [`sm/src/enclave.c`],
  [ResumeBegin、RevokeStep、RevokeDone、ValidatePass / ValidateFail], [`resume_enclave`（回収は `pmp_set_global(rid, PMP_NO_PERM)`）], [`sm/src/enclave.c`],
  [Enter], [`context_switch_to_enclave`], [`sm/src/enclave.c`],
  [StopShare], [`sbi_sm_stop_enclave_with_share` → `stop_enclave_with_share` → `context_switch_to_host`], [`sm/src/sm-sbi.c`, `sm/src/enclave.c`],
  [StopInvoluntary], [`sbi_sm_stop_enclave` → `stop_enclave`], [同上],
  [Exit], [`sbi_sm_exit_enclave` → `exit_enclave`], [同上],
  [Destroy、DestroyBody], [`destroy_enclave`], [`sm/src/enclave.c`],
  [検証関数（6節）], [`validate_adm_regions`], [`sm/src/adm.c`],
  [メタデータの取り込み], [`copy_adm_type_info`], [`sm/src/adm_utils.h`],
  [エンクレーブ側での領域の追加・削除とメタデータの生成（WF を保つ。10.4節）], [`adm_new_region`、`adm_remove_region`、`adm_gen_type_info`], [`sdk/src/edge/adm.c`],
  [`pmp[h][e]` の単一 hart 更新], [`pmp_set_keystone`], [`sm/src/pmp.c`],
  [`pmp[h][e]` の全 hart 更新], [`pmp_set_global` → `send_and_sync_pmp_ipi`], [`sm/src/pmp.c`, `sm/src/ipi.c`],
  [領域の重なり検査（K1）], [`detect_region_overlap`、`pmp_region_init`], [`sm/src/pmp.c`],
  [TOR / NAPOT の選択と配置（K2、K3、領域確保の柔軟性）], [`pmp_region_init`、`tor_region_init`、`napot_region_init`], [`sm/src/pmp.c`],
  [発行元制約（K5）], [`sbi_ecall_keystone_enclave_handler`（`cpu_is_enclave_context`）], [`sm/src/sm-sbi-opensbi.c`],
  [hart の HSM 操作（実装モデル。ホストだけが行う）], [OpenSBI 1.1 の HSM。エンクレーブ文脈からの呼び出しは `sbi_trap_handler_keystone_enclave` が拒否する], [`sm/src/sbi_trap_hack.c`, `sm/src/sm.c`],
  [`state[e]`], [`enclaves[eid].state`（実装の `ALLOCATED` は ID 確保から create 完了までの中間状態。設計モデルでは Create を原子的に扱うため現れない。実装モデルにはある）], [`sm/src/enclave.h`],
  [`share[e]`, `meta[e]`], [`enclaves[eid].adm_state_info`], [`sm/src/enclave.h`, `sm/src/adm.h`],
)

= 10. 検査状況

== 10.1 TLA+ による設計モデルの検査

仕様は `verif/tla/` にある。`make check` で検査、`make reach` で到達可能性の確認を行う。保証の範囲は、検査した構成の大きさまでである。

#table(
  columns: (3fr, 4fr, 9fr),
  table.header([*性質*], [*仕様・構成*], [*結果と扱い*]),
  [L1〜L10], [`ADM.tla` / `ADM.cfg`（hart 3、エンクレーブ 2）], [反例なし],
  [E1, E2], [同上], [反例なし。E1 は状態不変条件（`E1_Confidentiality`）と進入時の遷移の性質（`E1_RevokedBeforeEnter`）、E2 は遷移の性質（`E2_Integrity`）],
  [X1], [同上], [権限の値域に X がないため、モデルの構成上成り立つ。X2〜X4 は実装モデルで検査する（10.3節）],
  [並行性], [同上], [TLC は全インターリーブを探索するので、上の結果は任意の順序について成り立つ。ただし 5節の各遷移を原子的としている],
  [K1, K2 と K1 の帰結], [`ADMRegions.tla` / `ADMRegions.cfg`（hart 2、エンクレーブ 2、ページ 5）], [反例なし。UTM は配置していない（最低優先度のエントリの下にあるので、重なっても ADM のエントリが優先する）。実装の重なり検査は10.4節で検査した],
  [K3], [—], [TOR / NAPOT の符号化は実装の事項。モデルでは「エントリは自分の領域にちょうどマッチする」と仮定し、実装は10.4節の CBMC で検査した],
  [K4], [—], [遷移を原子的としているため、モデルの構成上成り立つ。実装は10.4節で検査した],
  [K6], [同上], [設計モデルでは仮定（RevokeDone のガード）。このガードを外すと L3 が破れることを確認],
  [V1], [—], [SM 自身の安全。10.4節で CBMC により検査],
  [V2], [—], [サンプルの検証関数についての確認。10.4節で CBMC により検査（上限つき）],
)

検査が空虚でないことは、次の2つで確かめている。

- *到達可能性*：RW 共有の検証を通って再開、2つのエンクレーブの同時実行、共有中の ADM が他エンクレーブの hart から書ける状態、回収の途中状態、検証が失敗する状態、のすべてに到達する。
- *変異試験*（以前の版のモデルで行ったもの）：回収段階の省略（L4 が破れる）、全 hart の回収を待たない（L3）、内容を検査しない（E2）、他エンクレーブとの重なり検査の省略（K1 と private memory の隔離）で、それぞれ違反が検出される。

== 10.2 Rocq による設計モデルの証明

証明は `verif/rocq/` にある。`make prove` で全証明を検査し、どの定理も公理に依存しないこと（`Print Assumptions` がすべて "Closed under the global context" を返すこと）を確認する。

証明するのは、E1・E2 と中間の性質（L1〜L10）である。不変条件は L1〜L10 を書いた13条件で、各 ID と Rocq のフィールド名の対応は付録 A に示す。`ADMRegions.v` は前提 K1・K2 の裏付けで、E1・E2 の証明はこれを使わない。証明の説明は `SUMMARY.pdf`、証明を自然演繹の証明図に起こしたものは `PROOF.pdf` にある。

TLA+ との違いは保証の範囲である。hart、エンクレーブ、ADM の内容、メタデータを任意の型とし（hart とエンクレーブ ID は等号が決定可能であることだけを仮定する）、構造述語 WF も任意の述語のまま扱う。TLA+ では WF(d, m) を d = m に固定していた。したがって以下の結果は構成の大きさによらない。

方法は次のとおり。`ADM.tla` の遷移を帰納的な遷移関係 `step` として書き写し、帰納的不変条件 `Inv` を定めて、初期状態で成り立ち各遷移で保たれることを示す。L1〜L10 と E1 は `Inv` から導く。E1 の進入時の部分と E2 は、到達可能な状態からの1ステップについての定理として述べる。定義と定理を数式で書いたものを付録 A に置く。証明図の原稿は `docs/PROOF.typ` で、図は `docs/prooftree.py` が生成する。`make prove-figures` は、図を Rocq の補題として書き出して検査する。

#table(
  columns: (3fr, 3fr, 10fr),
  table.header([*性質*], [*ファイル*], [*結果と扱い*]),
  [L1〜L10], [`ADM.v`], [証明済み],
  [E1, E2], [`ADM.v`], [証明済み。E1 は状態の性質と進入時の遷移の性質、E2 は進入時の遷移の性質で、任意の検証述語について成り立つ],
  [X1], [—], [権限の値域に X がないため、モデルの構成上成り立つ],
  [並行性], [`ADM.v`], [遷移関係は任意のインターリーブを許すので、上の結果は任意の順序について成り立つ。各遷移を原子的としている点は TLA+ と同じ],
  [K1, K2 と K1 の帰結], [`ADMRegions.v`], [証明済み。アドレスは任意の型、領域は任意の空でない集合で、連続性や整列は使わない],
  [K6], [—], [TLA+ と同じく仮定（RevokeDone のガード）],
)

補足：

- *不変条件*：L1〜L10 は、単独では帰納的にならないものがある。`Inv` は、L1 を2条件（実行中・進入中の hart は実行 hart である、実行 hart があれば状態と段階が整合する）、L8 を3条件（作成直後は停止の記録がない、書き込みを許す停止の後は共有状態が RW である、書き込みを許さない停止の後は RW でない）に分けて、13条件とする。
- *TLA+ との対応*：`ValidatePass` と `ValidateFail` は、ガードで runner を名指す（`runner s e = Some h`）。到達可能な状態では TLA+ の `runner[e]` と一致する。
- *領域付きモデルの網羅性*：`ADMRegions.v` の `step_cases` で、設計モデルの遷移が Create、DestroyFree、エンクレーブの存在を変えない遷移のいずれかであることを示した。したがって領域付きモデルの遷移は、設計モデルのすべての遷移を覆う。
- *空虚でないこと*：同じモデルに対する TLA+ の到達可能性確認（10.1節）で担保する。
- *検査時間*：`ADM.v` は約3分かかる。汎用の自動証明タクティクで、全遷移と不変条件の全節の組を場合分けしているためである。

== 10.3 実装モデルの検査

`make check-impl` は複数 hart の2構成と、2種類の UID・2種類の形状を持つ1 hart の構成を検査する。検証の到達確認では進入・拒否が起きた遷移を調べる。結果は本節の「結果」にまとめる。

仕様は `verif/tla/ADMImpl.tla` にある。設計モデル（`ADM.tla` など）とは独立したモジュールで、設計モデルには手を加えていない。`sm/src/` の `enclave.c`、`adm.c`、`ipi.c`、`pmp.c`、`sm.c` と OpenSBI 1.1 に従い、ロックを外す箇所や hart をまたぐ箇所で遷移を分割している。

モデル化の要点は次のとおり。

- *PMP*：hart ごとの ADM エントリ（NONE / R / RW / 未設定）で表す。未設定のエントリは最低優先度の OS 領域に落ち、ホスト文脈では全権限、エンクレーブ文脈では権限なしになる。性質はこの実効権限で述べる。
- *IPI と HSM*。権限を記録した後、割込みを受け取れるかを hart ごとに読み、選ばれた各 hart（発行元を含む）で権限を適用してから送り直す。各段階の間に hart の起動やサスペンドが入りうる。比較用の `atomic` 設定ではこれを1遷移にまとめる。HSM を呼ぶのはホストだけである（エンクレーブからの呼び出しは SM が拒否する。8節 \#18）。
- *作成の失敗*：`pmp_set_global` の後で create が失敗すると（`CreateFail`）、メタデータを消し、`pmp_unset_global` を全 hart に送ってから eid を返す（`CreateFree`）。
- *停止*：3種類の停止は、ロック内で状態を変える遷移と、ロックの外で `context_switch_to_host` を行う遷移（`StopSwitch`）に分けた。後者は、その時点の `share` を読む。
- *ADM の検証*。内容はヘッダの妥当性、UID と形状の組の集合、ペイロードで表す。形状は型・オフセット・サイズの制約を表す。全バイトゼロの ADM はヘッダが不正である。初回と RW 共有後の検証は SM が保存したスロットを使い、E2 は呼び出し時の引数と照合する。
- *性質*。L1 は進入中・実行中の hart の一意性、状態、スレッド数を調べる。L3 は読み取り専用共有からの復帰を含む全検証段階を扱う。L9 は領域を保持している RW 共有期間全体で保存スロットと引数の一致を要求する。X3 は検証失敗後の再実行禁止と破棄状態への移行を扱う。解放の完了には別の進行性の性質が必要である。
- *修正フラグ*。フラグでライフサイクルや PMP の処理を切り替える。構造検証の述語は各構成で共通とする。hart 再起動時の権限復元位置は `RestoreAt` で指定する。

#table(
  columns: (3fr, 1fr, 8fr),
  table.header([*フラグ*], [*差分*], [*修正の内容*]),
  [`FixValidateFail`], [\#1], [検証に失敗したエンクレーブを破棄する],
  [`FixStaleMeta`], [\#5], [stop のたびにメタデータ全体を置き換え（NULL なら空にする）、RONLY 共有からの resume でも消去する],
  [`FixNullRW`], [\#12], [RW 共有でメタデータが NULL の呼び出しと、RUNNING でないときの呼び出しを、状態を変える前に拒否する],
  [`FixShareType`], [\#6], [値域外の `share_type` を、状態を変える前に拒否する],
  [`FixDestroyGuard`], [\#11], [destroy を FRESH または STOPPED のときだけ受理する],
  [`FixHartRestart`], [\#7], [`pmp_set_global` / `pmp_unset_global` で領域ごとに全 hart への設定値を記録し、再起動した hart にその記録から ADM エントリを設定し直す。どこで設定し直すかは `RestoreAt` で選ぶ],
  [`FixNonRetSuspend`], [\#7], [SM が自前の HSM デバイスを登録し、非保持型サスペンドを拒否する],
  [`FixStopping`], [\#13], [停止をロック内で STOPPING にし、`context_switch_to_host` が終わってから STOPPED にする。STOPPING の間は resume / destroy を受理しない],
)

=== \#7 の修正方式

`RestoreAt` は次の3つから選ぶ。修正版（`ADMImplFixed.cfg`）は、OpenSBI を改変しない `init_resend` を使う。

#table(
  columns: (2fr, 9fr),
  table.header([*`RestoreAt`*], [*内容*]),
  [`init_resend`], [再起動した hart が `sm_init(false)`（OpenSBI の `final_init`）で記録から設定し直す。この時点の hart は START_PENDING で、OpenSBI は IPI の宛先を STARTED / SUSPENDED に絞るので、その後の更新が届かない。そこで `send_and_sync_pmp_ipi` は、通常の送信の後に、送信時のマスクに入っていなかった hart へ送り直す。START_PENDING の間は待つ。記録の書き込みと hart の状態の読み出しの間には `mb()` を置く。OpenSBI の変更は不要],
  [`init`], [`sm_init(false)` で設定し直すだけで、送り直さない],
  [`started`], [OpenSBI にフックを追加し、STARTED になった後、S モードへ移る直前に設定し直す。OpenSBI のパッチが要る],
)

送り直しの対象は定数 `Resend` で選ぶ。修正版は `mask` である。

#table(
  columns: (2fr, 9fr),
  table.header([*`Resend`*], [*送り直しの対象*]),
  [`mask`], [送信時のマスクに入っていなかった hart すべて。START_PENDING でなくなるのを待ち、送る（interruptible でない hart は OpenSBI が宛先から外す）],
  [`state`], [送り直しのループがその hart を見た時点で START_PENDING だった hart。最初の修正はこの方式だった],
  [`atomic`], [`pmp_set_global` 全体を1つの遷移とする。以前のモデルの扱い],
)

`state` には競合がある。再起動中の hart が記録から設定し直した後に、送信側がマスクを読み、その hart が STARTED になってから送り直しのループがその hart を見ると、その hart はマスクにも送り直しにも入らない。OpenSBI は `final_init`（`sm_init`、コンソール出力を含む）の後に STARTED にするので、この窓は実在する。`atomic` はマスクの読み出しとループを同時とみなすので、この競合を探索しない。

非保持型サスペンドから復帰した hart は `final_init` を通らないので、`init_resend` と `init` では設定し直せない。OpenSBI の `hart_resume` フックは `sbi_hart_pmp_configure` より前に呼ばれるので、これも使えない。そこで `FixNonRetSuspend` で非保持型サスペンドそのものを拒否する。SM は `sm_init(cold)` で `sbi_hsm_set_device` により HSM デバイスを登録する。その `hart_suspend` は、非保持型には `SBI_ENOTSUPP` 以外のエラーを返し（OpenSBI は既定実装へフォールバックしない）、保持型には `SBI_ENOTSUPP` を返す（既定の `wfi` が使われる）。`hart_start` と `hart_stop` は登録しない。既に別の HSM デバイスがある場合は保護できないので起動を止める。OpenSBI 1.1 の generic、fu540、mpfs プラットフォームは HSM デバイスを登録しない。また、既定の非保持型サスペンドは実際には `wfi` するだけで電源を落とさないので、拒否しても実害はない。

=== 結果

構成は、特に断らない限り hart 2、エンクレーブ 1 である。

- *修正前の実装*（`make impl-original`）：17項目すべてに反例がある。
- *現在の実装*（`make impl`。すべての差分を修正済みで、修正版と同じ構成）：17項目すべてが成り立つ。
- *\#1, \#5, \#7, \#13 の修正前*（\#6, \#11, \#12 だけを修正した構成）：\#7 と \#13 による L2〜L7, L10, E1, E2, X2、\#1 による X3（設計どおりの形）、\#5 による L9, E2 に反例がある。\#7 だけを修正しても、\#13 によって同じ性質が破れたままである。
- *修正版*（`make check-impl`）：次の3構成で、すべての性質が成り立つ（TLC 2.19）。

  #table(
    columns: (3fr, 2fr, 2fr, 2fr, 2fr),
    table.header([*hart・エンクレーブ*], [*UID・形状の種類*], [*異なる状態数*], [*探索の深さ*], [*時間*]),
    [1・1], [2・2], [約 159 万], [40], [1分52秒],
    [3・1], [2・1], [約 5.28 億], [86], [5時間24分],
    [2・2], [1・1], [約 9.51 億], [127], [7時間43分],
  )

  時間は、他の検査と並行して実行したときの値である。TLC は状態を 64 ビットの指紋で区別するので、指紋の衝突で一部の状態を調べ損ねることがありうる。その確率の TLC による見積もり（計算値／実際の指紋に基づく値）は、hart 3 の構成で 0.086／0.032、エンクレーブ 2 の構成で 0.20／0.33、hart 1 の構成で 10#super[-5] 未満である。

  到達可能性は 16 項目すべてに到達する。
  - 状態の7項目（hart 2・エンクレーブ 1 の構成）：RW 共有後の再開、hart 停止中の実行、検証失敗、RW 共有中の hart 再起動、停止の切り替え途中、回収の送り直しの待機、作成の失敗。
  - 検証の遷移の9項目（hart 1 の構成）：領域のない ADM での初回の進入、空のメタデータでの RW 共有後の進入、全バイトゼロの ADM の拒否、2領域の ADM の受理、UID は一致するが片方の形状が違う ADM の拒否、メタデータの UID が重複する場合の拒否、形状の不一致の拒否、読み取り専用共有からの進入、ペイロードだけが変わった ADM の受理。
- *送り直しの対象の比較*（`make impl-resend`。修正版の `Resend` だけを変える）：`state` では L2〜L7, L10, E1, E2, X2 が破れる。`atomic` では17項目すべてが成り立ち、競合は見えない。
- *\#7 の修正方式の比較*（`make impl-ablation` と `make impl-restart`。修正版の \#7 の部分だけを変える）：

  #table(
    columns: (4fr, 3fr, 6fr),
    table.header([*`RestoreAt`*], [*非保持型サスペンドの拒否*], [*結果*]),
    [`init_resend`（OpenSBI の変更なし）], [あり], [17項目すべて成り立つ（修正版）],
    [`init_resend`], [なし], [L2〜L7, L10, E1, E2, X2 が破れる],
    [`init`（送り直しなし）], [あり], [L2〜L7, L10, E1, E2, X2 が破れる],
    [`started`（OpenSBI のパッチ）], [なし], [17項目すべて成り立つ],
  )
- *切り分け*（`make impl-ablation`）：修正版から修正を1つだけ外したときに破れる性質は次のとおり。

#table(
  columns: (2fr, 1fr, 8fr),
  table.header([*外した修正*], [*差分*], [*破れる性質*]),
  [`FixHartRestart`], [\#7], [L2〜L7, L10, E1, E2, X2],
  [`FixNonRetSuspend`], [\#7], [L2〜L7, L10, E1, E2, X2],
  [`FixStopping`], [\#13], [L2〜L7, L10, E1, E2, X2],
  [`FixNullRW`], [\#12], [17項目すべて],
  [`FixDestroyGuard`], [\#11], [17項目すべて],
  [`FixStaleMeta`], [\#5], [L9, E2],
  [`FixValidateFail`], [\#1], [X3（設計どおりの形のみ。弱い形は成り立つ）],
  [`FixShareType`], [\#6], [なし],
)

`FixDestroyGuard` を外したときの L9 の反例は、作成の失敗経路（\#17 の修正とともにモデルに加えた遷移）を通る。作成中に受理された destroy と、失敗した作成の後始末が、同じ eid について両方進む。

=== 主な反例

+ *HSM による hart の再起動（\#7）*：ホストが hart を hart_stop してから hart_start すると、その hart には SM 領域と OS 領域しか設定されない。その hart のホストは、OS 領域を通じて全メモリに全権限を持つ。エンクレーブが別の hart で実行中でも ADM を読み書きでき、L4 と E1 が破れる（EPM も同様と考えられる）。ホストだけで成立し、エンクレーブ側の協力は要らない。元の Keystone に由来する。非保持型サスペンドからの復帰でも同じことが起きる。

  再起動した hart に `sm_init(false)` で設定し直すだけでは足りない（`RestoreAt = init`）。その hart は START_PENDING のまま設定を終え、STARTED になるまでの間に他の hart が行った `pmp_set_global` を受け取らない。たとえば、エンクレーブの create 直後や resume による回収の直後に、その hart だけが古い権限を持ったまま STARTED になる。

  送り直しの対象を、ループが見た時点の状態で決めても足りない（`Resend = state`）。反例は次のとおり。hart A が再起動して設定し直す（START_PENDING）。hart B が create の `pmp_set_global` を始め、A はマスクに入らない。A が STARTED になる。B のループは A を START_PENDING でないと見て飛ばす。A には新しいエンクレーブのエントリがなく、エンクレーブの実行中に A のホストが ADM を読み書きできる。
+ *停止と再開の競合（\#13、新規）*：停止した hart がロックを外してから `context_switch_to_host` を終えるまでの間に、別の hart から次のことができる。
  - resume する。resume の回収（`pmp_set_global(NO_PERM)`）が先に終わり、その後で停止側が RW 共有を全 hart に付与する。エンクレーブは再開しているのに、ホストの hart が RW を持つ（E1、L3）。
  - destroy してから同じ ID で create する。遅れた `context_switch_to_host` は新しいエンクレーブの `share`（create 直後は RW）を読み、その ADM に全 hart で RW を付与する（L2）。共有を指定しない exit や割込みによる停止でも起きる。

  ホストは停止の直後に resume や destroy を発行するだけでよい。モデル化していないが、`threads[0]` のレジスタ文脈の入れ替えも、resume 側の入れ替えと競合する。
+ *NULL メタデータでの RW 共有（\#12、新規）*：`stop_enclave_with_share` がこの呼び出しを拒否するのは、状態を STOPPED（`n_thread = 0`）にした後である。エンクレーブはエラーを受け取って実行を続ける。ホストは別の hart から次のことができる。
  - resume して、同じエンクレーブを2つの hart で実行させる（L1、L4）。
  - 実行中のエンクレーブを destroy する。ゼロ化の後にエンクレーブが書いた内容が、領域の解放とともにホストへ渡る（L7、E1）。

  ランタイムの `dispatch_edgecall_ocall_with_share` は eapp が渡した引数をそのまま SM に渡すので、eapp の呼び出し方ひとつでこの経路に入る。
+ *二重 destroy（\#11）*：DESTROYING も destroy のガードを通るため、同じ ID への destroy が2つの hart で並行に進みうる。遅れた側が、先に完了した破棄の後に同じ ID で作られた新しいエンクレーブの ADM をゼロ化し、エントリを解除する。新しいエンクレーブの実行中に、その ADM がホストへ露出する（L4、E1）。ホストだけで成立するが、遅れた側の破棄処理と、新しいエンクレーブの作成・実行が交錯するタイミングを要する。元の Keystone に由来する。
+ *メタデータの残留（\#5）*：NONE または RONLY 共有の停止で渡したメタデータが残り、後の RW 共有の検証に使われる。エンクレーブが今回渡していない UID の領域をホストが置いても、検証を通る（L9、E2）。
+ *検証失敗（\#1）*：エンクレーブは破棄されず、RUNNING・`n_thread = 1` のまま残る。実行もされないので、X3 の弱い形は成り立つ。ゼロ化と PMP エントリの解放が行われない、資源の問題にとどまる。
+ *`share_type`（\#6）*：単独では、どの性質も破らない。

=== 注意

- 反例はモデル上のものである。QEMU での確認は10.5節にある（\#7 と \#13）。OpenSBI の挙動は、ビルドに使う 1.1 のソースの読解に基づく。
- モデルの遷移は、修正後の `sm/src` と OpenSBI 1.1 のコードと遷移ごとに照合した（対応は9節）。照合で見つけた \#17 と \#18 は修正した。以下に挙げるずれは、モデルの方が広いと判断したもの、またはモデルの外として扱うものである。モデルの方が広いという判断は議論によるもので、TLC では確かめていない。
- EPM と UTM はモデル化していない。create は、`pmp_set_global` を呼ぶまでを1つの遷移とする。それより前の失敗は状態を変えない（K4）。モデルのエンクレーブはどれも ADM を持ち、領域はエンクレーブと1対1なので、\#17 の修正の有無はモデルでは区別できない。\#17 は10.4節の CBMC で検査した。
- 権限の記録からマスクの参照までの順序は `pmp_lock` と `mb()` を前提とする。最初のマスクの読み出しと配送はそれぞれ hart ごとに任意の順で行う。OpenSBI 内部によるマスクの絞り込みは、配送時に対象 hart の状態を見る操作で抽象化している。
- `sbi_ipi_send_many` は、送信の直前にマスクを読み直す。モデルにこの段階はない。結果が変わるのは、2回の読み出しの間にマスクを出て戻った hart だけである。修正版でマスクに戻る経路は再起動だけで（非保持型サスペンドは拒否する）、再起動した hart は最初の読み出しより前に書かれた記録から設定し直すので、結果は同じになる。
- エンクレーブを実行中の hart は、M モードのソフトウェア割込みを受けると、まずエンクレーブを停止させる（`sbi_trap_hack.c`）。PMP の更新は、ホストへ戻ってから処理する。モデルは、エンクレーブを走らせたまま更新を受ける動作も含む。実装の動作は、`StopInvoluntary`、`StopSwitch`、`GDeliver` の順の遷移としてモデルにある。
- hart_stop の STOP_PENDING は、STOPPED への遷移にまとめた。STOP_PENDING の hart はマスクに入らず、S モードのコードも実行しない。
- マスクを読んだ後で送信先の hart が停止すると、送信側は同期を待ち続けうる。停止した hart は要求を処理せず、再起動時に OpenSBI 1.1 が要求の待ち行列を初期化するからである。モデルはこの配送を飛ばして進めるので、この待ちを表さない。安全性ではなく進行性の問題で、起こせるのはホスト自身だけである。
- 送り直しのループは hart を番号順に見るが、モデルは任意の順で見る。
- 送り直しの競合は時間の窓が狭く、QEMU での再現は試みていない。
- 修正フラグは修正方針の一案をモデル化したもので、実装を修正したものではない。モデル化した差分（\#1, \#5, \#6, \#7, \#11, \#12, \#13）は、いずれも実装も修正済みである。

== 10.4 CBMC による実装の検査

ハーネスは `verif/cbmc/` にある。`make cbmc` で、`sm/src/adm.c` の `validate_adm_regions`、`sdk/src/edge/adm.c` のエンクレーブ側ライブラリ、`sm/src/pmp.c` の領域割当を、そのまま CBMC で検査する。

=== 検証関数（V1、V2）

`validate_adm_regions` について、ADM は大きさ S（2#super[40] 未満）の任意の内容を持つメモリ、メタデータは任意の16エントリとする。算術は128ビットで行い、回り込みによる見逃しを防ぐ。

#table(
  columns: (2fr, 4fr, 8fr),
  table.header([*性質*], [*ハーネス・範囲*], [*結果*]),
  [V1], [`v1.c`。任意の S > 0、領域数16以下、任意のメタデータ], [ADM の範囲外を読まない、ADM に書き込まない、桁あふれしない、停止する（ループの展開が足りている）ことを確認],
  [V2], [`v2.c`。S ≥ ADM ヘッダ、領域数 `N_MAX` 以下、メタデータの UID は互いに異なる], [W1〜W12 が成り立つ（`N_MAX` = 2〜6 で確認）。2つの領域を持つ有効な ADM が存在することも確かめ、検査が空虚でないことを確認。メタデータの UID に重複がある場合は、検証が成功しないことを別に確認（`-DDUP_META`、`N_MAX` = 2）],
)

修正前の実装では、次の反例が見つかった（`N_MAX` = 2）。

- V1：`data->offset + data->size` の桁あふれ（\#4）、`meta.size` × 要素幅の桁あふれ。S が ADM ヘッダより小さいと範囲外を読むが、ADM はページ単位なので実際には起きない。
- V2：W2（UID の重複、期待する領域の欠落。\#2）、W3（領域ヘッダが ADM ヘッダと重なる）、W4（桁あふれ。\#4）、W6（ヘッダ同士・ヘッダとデータ・データ同士の重なり。\#4）、W7（型を照合しない。\#3）、W9（掛け算の桁あふれ）。W1、W5、W8 は成り立っていた。

エンクレーブ側のライブラリを使うエンクレーブへの影響が最も大きいのは W4 である。可変長配列型の領域に巨大な `size` を書けば、`offset + size` が回り込んで検証を通る。ライブラリはその `size` を信じるので、エンクレーブは ADM の外を読み書きする。

修正（`adm.c`）：

- 領域数をメタデータの使用中エントリ数と照合し、UID の重複と未知の UID を拒否する（W2）。
- 領域ヘッダは ADM ヘッダの後ろ・ADM の中にあり、直前のヘッダと重ならないこと（W3、W5、W6）。
- データ本体の範囲を `size > S || offset > S - size` の形で検査し（W4）、ADM ヘッダ・すべての領域ヘッダ・他のデータ本体と重ならないこと（W6）。
- 領域ヘッダの型をメタデータと照合する（W7）。大きさは割り算で照合する（W9）。
- データ本体が領域ヘッダの直後にあること（W10）、`free_list` がすべての領域より後ろにあること（W11）、領域ヘッダの位置と `free_list` が 8 の倍数であること（W12）を検査する（\#16）。
- ADM の各フィールドを一度だけ読む。
- 新しいエラーコード `ADM_REGION_COUNT_MISMATCH`、`ADM_INVALID_UID`、`ADM_TYPE_MISMATCH`、`ADM_HEADER_NOT_ADJACENT`、`ADM_MISALIGNED`、`ADM_INVALID_FREE_LIST` を追加した。

W10〜W12 を足す前の検証関数では、この3条件に反例が出る（`N_MAX` = 2）。ホスト側の SDK が作る最初の ADM と、修正後のライブラリが作る ADM は、W10〜W12 を含む検査を通る（次項と10.5節）。ランタイムは stop のたびにすべての領域をメタデータとして渡す。

保証の範囲：V2 は領域数6以下での結果である（領域数6で約68分）。各条件は高々2つの領域の関係なので、上限を上げても新しい種類の違反は生じないと考えられるが、証明はしていない。領域数16のままでは、記号的な位置からの読み出しが多く、検査が終わらなかった。V1 は領域数16まで含む（検査に約28分）。

`v2_examples.c` には、空メタデータに対するゼロ埋めヘッダの拒否と整形式の空 ADM の受理、2領域でのメタデータ一致時の受理と第2領域のオフセットだけが異なる場合の拒否を追加した。4件とも期待どおりの結果になる。

=== エンクレーブ側のライブラリ（\#16）

`admlib.c` は、SM の検証関数が受理する任意の ADM（メタデータも任意）から始めて、`sdk/src/edge/adm.c` の `adm_new_region`、`adm_set_bytes`、`adm_remove_region`、`adm_reset` のどれかを任意の引数で1回呼び、次を確かめる。検証関数は `sm/src/adm.c` のものをそのまま使う。

- ADM のヘッダ長から `S_FIX` までの各整数 S と4操作の組を順次検査する。各実行では S バイトの固定長配列を使い、CBMC のポインタ検査で各アクセスの境界を検査する。
- 残存領域は UID で取得でき、サイズとヘッダ・データのオフセットを保つ。長さ 0 の領域も対象とし、データがある場合は任意の1バイトの保存も調べる。
- 操作の後の ADM は、`adm_gen_type_info` が作るメタデータで再び検証を通る。つまり、ライブラリは WF を保つ。
- 追加した領域は ADM の中にあり、UID で引ける。`adm_set_bytes` では、渡したバイト列が領域に入っている。
- `adm_reset` の後は、領域がなく、ヘッダより後ろはすべて 0 で、検証を通る（他の領域が残ることは求めない）。

追加する領域は、UID が非零で、大きさが型に合うものとする。`memset` と `memcpy` のモデルは、SDK が渡す書き込み範囲が ADM 内に収まり、reset 以外ではヘッダの後ろにあることを表明する。コピー元は別オブジェクトにあり、指定バイト数を読めることも表明する。モデルは ADM を固定順に走査し、指定範囲内の各バイトだけを更新する。

現行のハーネスでは、領域数上限 2 のもとで、ADM 長 272〜336 バイトの 65 通りと4操作の組、計 260 実行のすべてで全項目が成り立つ（CBMC 6.8.0）。到達確認の5実行では、次の8項目に到達する。領域の追加、長さ 0 の領域の保存、バイト列の設定、大きさ 0 の設定の拒否、領域の削除、最後以外の領域の削除、領域のある ADM の初期化、`S_FIX` より短い ADM での操作の完了。

時間のほとんどは `adm_set_bytes` にかかる。領域が入る 296 バイト以上では1実行に 20〜40 分かかり、他の3操作は4分以内に終わる。全体は逐次実行に換算して約 19 時間で、8 並列（`LIB_JOBS=8`）では2時間 45 分だった。ピーク RSS は 336 バイトの `adm_set_bytes` で 11.1 GiB、同じ長さの追加と削除で 4.4 GiB 以下である。プロセスごとの仮想アドレス空間の上限（`LIB_MEMORY_GIB`）は既定で 16 GiB とした。8 GiB では 297 バイトの `adm_set_bytes`（ピーク RSS 7.8 GiB）が完了しない。時間とメモリは、他の検査と並行して実行したときの値である。

次の表は旧ハーネスでの測定値である。当時は S が `S_FIX` に等しい場合だけが操作に到達し、長さ 0 の既存領域を保存性の検査に選べなかった。

#table(
  columns: (3fr, 2fr, 8fr),
  table.header([*操作前の領域数*], [*`S_FIX`*], [*旧ハーネスの結果*]),
  [1 以下], [304], [全項目が成り立つ（約4分）。追加、バイト列の設定、削除、領域のある ADM の初期化に到達することも確認],
  [2 以下], [336], [全項目が成り立つ（約9分）。上に加えて、最後以外の領域の削除に到達することも確認],
  [4 以下], [512], [同上（約90分）],
  [6 以下], [640], [同上（約7時間46分）],
)

時間は到達確認を含む。`make cbmc` は2行目の設定で検査する（`LIB_N`、`LIB_S` で変えられる）。修正前のライブラリと検証関数では、1行目の設定で、ADM の外への書き込みを含む反例が出る（追加と削除だけのハーネスで、644項目中34項目）。

この検査で、さらに2つの誤りが見つかった。どちらも修正済みである。

- 領域ヘッダの位置が 8 の倍数でない ADM が検証を通り、その最後の領域を消すと `free_list` が 8 の倍数でなくなる。W12 に領域ヘッダの位置を加えた。領域ヘッダは SM も M モードで読むので、位置が揃っていることは SM にとっても望ましい。
- `adm_gen_type_info` とランタイムは、メタデータの大きさにバイト数を入れていた。SM は固定長配列（`STATIC_ARR_16/32/64`）の大きさを要素数として照合するので（6.2節 `SizeOK`）、この型の領域を持つ ADM は、RW 共有の後の検証を必ず落ちる。ライブラリが要素数を入れるようにし、ランタイムは `adm_gen_type_info` を呼ぶようにした。

保証の範囲：領域の数と ADM の大きさは小さい値に限る（上の表）。ADM 内の動的確保（`adm_alloc.c`）は対象外である（1.2節）。ライブラリは検証結果を信頼して ADM をたどる。したがって「ADM の外に書かない」は、サンプルの検証関数（上限つきの検査）を前提にした結果である。検証結果に頼らないエンクレーブは、`offset` と `size` を自分で確かめる必要がある。

削除は他の領域を動かさない。修正前は後ろの領域を前に詰めていたので、それらの領域へのポインタ、ホストに渡す ADM 内オフセット、動的確保のアロケータが持つポインタが、削除のたびに無効になっていた。代わりに、最後以外の領域を消した場所は、それより後ろの領域がすべて消えるまで再利用されない。ランタイムの syscall 用の領域は通常は最後にあるので、この穴は増えない。

ホスト側の SDK（`sdk/src/host/AdditionalDataMemory.cpp`）にも誤りがあった。最初の ADM を作るとき、容量の見積もりが実際の配置より小さく、ADM がほぼ満杯だと末尾を越えて書く（400 バイトの ADM に 64 バイトと 16 バイトの領域を置くと、8 バイト越える。単体テストで確認した）。書く先はホスト自身のメモリで、7節の性質には関係しないが、配置と同じ計算で確かめるように直した。

=== PMP 領域の割当（K1〜K4）

`pmp_regions.c` は `sm/src/pmp.c` をそのまま取り込み、PMP の CSR を配列に置き換えて検査する（OpenSBI のヘッダは、SM のビルドに使うパッチ済みのものを使う）。`sm_init` と同じく SM 領域と OS 領域を作った後、任意の K 回の操作（`PMP_PRI_ANY` または `PMP_PRI_BOTTOM` での割り当て、SM・OS 以外の任意の領域の解放）を行い、`PMP_PRI_ANY` / `PMP_PRI_TOP` で作った任意の領域について次を確かめる。物理アドレスは56ビット、pmpaddr は54ビットとする。

- K1：OS 領域を除く他のどの領域とも、アドレス範囲が重ならない。
- K2：エントリは SM のエントリより後、OS のエントリより前にある。
- K3：他の領域とエントリを共有しない。その領域だけを書き込んだとき、エントリがマッチするアドレスの集合はちょうど `[addr, addr + size)` である（RISC-V の TOR / NAPOT のマッチ規則で計算する）。
- K4：割り当てが失敗したとき、`reg_bitmap` と `region_def_bitmap` は変わらない。

修正前の実装では、K2 と K3（エントリの共有）に反例があった（8節 \#14）。反例は、UTM を割り当てて解放した後に TOR の領域を3つ割り当て（レジスタ1〜6）、さらに NAPOT の領域を割り当てるとレジスタ7（OS と共有）を受け取る、というものである。`PMP_PRI_ANY` の空き探索から最下位のレジスタを除いて修正した後は、K = 6（約27分）と K = 8（約88分）で全項目が成り立つ。TOR・NAPOT 両方の領域と、割り当てと違う順の解放に到達することも確かめた。K3 の符号化（TOR の下限レジスタ、NAPOT のマスク）と K4 は、修正前から成り立っていた。

`create_enclave` の失敗時の後始末のうち、PMP 領域の側はコード読解で確認した。割り当てた領域を逆順に解放し、設定した全 hart のエントリを解除してから eid を返す。エンクレーブ表の側は、後述の「エンクレーブ表」で CBMC により検査した。

=== SBI の引数のアドレス（H8、\#15）

`h8.c` は、`sm-sbi.c` の SBI 関数（create、destroy、run、resume、attest、封印鍵、stop、exit、共有つきの stop、プラグイン、乱数）のどれかを、任意の引数と任意の内容のエンクレーブ表で1回呼ぶ。`enclave.c`、`sm-sbi.c`、`plugins/` は実物で、PMP、文脈の切り替え、鍵導出と署名、検証関数、ハッシュ計算はスタブである。物理メモリを表すオブジェクトは呼び出し元エンクレーブの EPM だけなので、SM が引数の値をそのままアドレスとして読み書きすれば、ポインタ検査が失敗する。確かめる内容は次のとおり。

- MPRV 経由の複写（`copy_to_sm`、`copy_from_sm`）が読み書きするのは、SM 側ではバッファの中だけである（呼び出し元側のアドレスは、呼び出し元の権限で PMP が検査する）。
- 鍵導出と署名が読み書きするのは、呼び出し元の EPM の中か SM の中だけである。識別子の長さは 1024 バイト以下である。
- `sbi_memset` の対象は、PMP 領域として登録された範囲の中である（作成時の UTM、破棄時の EPM と ADM）。

#table(
  columns: (4fr, 8fr),
  table.header([*検査*], [*結果*]),
  [`h8.c`。エンクレーブ表の各エントリ（`EID` = 0〜15）と、表の外の id（16、2#super[32] − 1）], [全項目が成り立つ（各 529 項目、1つあたり1〜3分）。封印鍵の導出、報告書の書き出し、作成、破棄、メタデータつきの停止、プラグインの書き出しに到達することも確認],
  [`mprv.c`。`mprv.h` の複写ループ。長さ 80 バイト以下、2つのアドレスの整列の全組合せ], [複写は順に隙間なく進み、長さの範囲を出ず、失敗で打ち切られ、成功なら全長を覆う。整列した複写と整列していない複写に到達することも確認],
  [対照：`get_sealing_key` の確認を外した SM（`verif/qemu/unfix-15.patch`）], [`h8.c` が失敗する（鍵の書き込み先、識別子の読み出し元、識別子の長さなど 7 項目）],
)

エンクレーブ表の添字は、実行ごとに定数にしている（記号値のままでは検査が終わらない）。`make cbmc` は `EID` = 0, 15, 16 で検査する（`H8_EIDS` で変えられる）。複写ループの検査では、アドレスを 8 未満の値で代表させた（ループはアドレスを整列の判定にしか使わない）。

=== エンクレーブ表（K4、\#17）

`h8.c` を `TABLE` を定義して実行すると、H8 の代わりに次を確かめる。呼び出しの前に空いているエントリ（`state = INVALID`）がすべて初期化されていれば、どの SBI 関数を任意の引数で1回呼んだ後も、空いているエントリはすべて初期化されている。初期化されたエントリとは、`enclave_init_metadata` が残すとおり、領域を持たず（`regions[]` がすべて `REGION_INVALID`）、ADM の設定を持たない（`adm_default_protection = DEFAULT_NOPERM`、`type_info` がすべて未使用）ものである。`create_enclave` は、これらのフィールドを、作る領域と ADM の分だけ書く。他のフィールドは毎回の作成で書くか、ADM の領域があるときだけ使われる。作成の失敗（PMP 領域の確保、`platform_create_enclave`、ハッシュ計算）、破棄、検証の失敗による破棄がこの検査の対象である。

#table(
  columns: (4fr, 8fr),
  table.header([*検査*], [*結果*]),
  [`h8.c` の `TABLE`。`EID` = 0, 15, 16], [全項目が成り立つ（各 557 項目、1つあたり 13〜37 分）。ADM のある作成がエントリを書いた後で失敗する経路、破棄、検証の失敗による破棄に到達することも確認（`EID` = 0）],
  [対照：作成の失敗経路の `clear_enclave_metadata` を外した SM（`verif/cbmc/unfix-17.patch`）], [`EID` = 0 で失敗する（空いたエントリに領域か ADM の設定が残る）],
)

時間は、TLC と並行して実行したときの値である。

== 10.5 QEMU での確認

`verif/qemu/run-tests.sh [BIOS]` は、`run-virt` のイメージを新しいオーバーレイで起動し（`BIOS` を与えると SM をそれに差し替える）、テストアプリ `admfail.ke` と `admpeek.ke` を送り込んで実行する。

- `admpeek`（\#7）：エンクレーブを作った後、CPU ホットプラグで CPU を停止・再起動し、その CPU からホストの ADM のマッピングを読む。
- `admfail`（\#1）：エンクレーブが RW 共有で ADM を渡している間に、ホストが ADM ヘッダを壊す。再開時の検証は失敗し、SM がエンクレーブを破棄する。続く SDK の destroy が成功するかを見る。

#table(
  columns: (4fr, 6fr, 6fr),
  table.header([*確認*], [*修正後の SM*], [*修正前の SM（`ee980f5`）*]),
  [`admpeek`（CPU 1、CPU 3）], [再起動の前後とも ADM へのアクセスは例外になる], [再起動後、ホストが ADM を読める（\#7 を再現）],
  [`admfail`（壊さない）], [正常に終了], [正常に終了],
  [`admfail`（壊す）], [SM が破棄し（`exceeded maximum number of slot`）、SDK の destroy も成功。8回繰り返しても資源は尽きない], [SM はエンクレーブを残す。以後の作成が失敗する],
)

修正後の SM では、再起動した CPU に固定したエンクレーブ（`hello-adm.ke`、`admfail.ke`）も動作した。送り直しを直した後の SM でも、表の結果は同じである。\#13 は次項で扱う。\#15 は、`admfail` の eapp が正規のランタイム経由で封印鍵を求めて確かめた。修正後の SM は 8 バイトの識別子に鍵を返し、2000 バイトの識別子を拒否する。\#15 の修正前の SM（`fb37c88`）は 2000 バイトも受け付ける。EPM の外のアドレスは、正規のランタイムでは渡せない（自分のバッファしか渡さない）。そこで `verif/qemu/run-seal.sh [BIOS]` は、鍵の書き込み先として UTM の先頭を渡すランタイム（`verif/qemu/seal-outside.patch`）で `admfail` を作り直して実行する。修正後の SM はこの要求を拒否する。`get_sealing_key` の確認だけを外した SM（`verif/qemu/unfix-15.patch`）は受理し、UTM に鍵が書き込まれる。\#16 は、`admfail` の eapp が、ランタイムの syscall 用の領域の後ろに領域を作り、次の syscall（ランタイムが自分の領域を消して作り直す）の後でその位置と内容を確かめる。修正後は位置も内容も保たれ、続く RW 共有からの再開も成功する。修正前のライブラリと SM（`fb37c88`）では、ホストが ADM を壊さなくても検証が失敗し（`region are overlapped`）、エンクレーブは破棄される。ADM 経由でファイル入出力を委譲する `iotest-adm.ke` と `iotest-adm-nocpy.ke`（後者は ADM 内の動的確保を使う）も、修正後の SM・ライブラリ・ランタイムで動作した。新しいドライバは修正後の SM を前提とする（修正前の SM と組み合わせると、検証失敗後に SM が保護したままのメモリをドライバが解放する）。

=== 停止と再開の競合（\#13）

`verif/qemu/run-race.sh [BIOS]` は `admrace.ke` を実行する。eapp は、RW 共有の停止と共有なしの停止を交互に繰り返す。ホストは2つのスレッド（CPU 1、CPU 2）で resume を発行する。一方が RW 共有の停止までエンクレーブを走らせる間、他方は resume を出し続けるので、停止の直後に別の hart からの resume が届く。resume が受理された側は、共有なしの停止まで単独で走らせ、そこで全 CPU から ADM を読む。共有なしで停止している間は、どの CPU からも読めてはならない。開始時に、競合のない状態で、RW 共有の停止中は全 CPU から読め、共有なしの停止中はどの CPU からも読めないことを確かめる。

#table(
  columns: (5fr, 11fr),
  table.header([*SM*], [*結果*]),
  [修正後], [2万回の検査を完走し、ADM を読めた回はない（2回の実行とも）],
  [\#13 の修正だけを外したもの（`verif/qemu/unfix-13.patch`）], [5回の実行すべてで、開始から数秒以内に、エンクレーブを走らせている CPU が応答しなくなる（Linux が hard LOCKUP を報告）。1000回の検査に達した実行はない],
)

修正を外した SM で止まった hart を QEMU のモニタで調べると（1回）、M モードで停止しており、`mcause` は命令アクセス例外、`mepc` と `mtval` はランタイムのアドレス（`0xffffffffc0000040`）であった。エンクレーブのレジスタ文脈と、その hart の PMP 設定が食い違っている。停止側の `context_switch_to_host` が終わる前に resume が受理され、両者が `threads[0]` と PMP を並行に切り替えた結果と考えられる（10.3節の反例で、モデル化していないとした文脈の入れ替えの競合）。

したがって、\#13 の原因（停止の途中で resume が受理される）と、修正でそれが起きなくなることは QEMU で確かめた。モデルの反例にある PMP の露出（エンクレーブの再開後にホストが RW を持つ）は、その前に機械が止まるため観測していない。

== 10.6 今後

+ H8 の検査（10.4節）でスタブにした EPM のハッシュ計算（`validate_and_hash_enclave`。ページ表をたどる）と、複写のアセンブリ（`mprv.S`）は、読み書きの範囲を確かめていない。
+ \#17 と \#18 を修正した SM では、10.5節の QEMU での確認をまだ行っていない。

#rocq-appendix("ja")
