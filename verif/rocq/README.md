# Rocq コードの逐条解説

`verif/rocq/` にある3つのファイルを、上から順に、コードと説明を1対1で並べて説明する。

| ファイル | 行数 | 内容 | この文書 |
|---|---|---|---|
| `ADM.v` | 684 | 設計モデル、不変条件、中間の性質 L1〜L10、機密性 E1、完全性 E2 | 1節 |
| `ADMRegions.v` | 319 | 領域の配置を加えたモデル。前提 K1・K2 の裏付け | 2節 |
| `Assumptions.v` | 27 | どの定理も公理に依存しないことの検査 | 3節 |

この文書の読み方は次のとおり。

- `coq` のコードブロックは原文そのままである。直前に行番号を示す。上から順につなぐと、空行を除いて元のファイルになる。原文のコメントは英語のまま載せる。
- `text` のコードブロックは、Rocq が表示する証明の途中の状態（ゴール）である。原文にはない。関係する仮定だけを抜き出してある。
- H、K、R、L、E、X、V で始まる ID は、`MODEL.pdf` 7節のものである（H・K：仮定、R：設計要件、L：中間の性質、E：最終的な性質）。
- モデルそのものの説明は `MODEL.pdf`、定理の意味と証明の構成は `SUMMARY.pdf`、証明を自然演繹の図にしたものは `PROOF.pdf` にある。この文書は、コードの各行が何を書いているかに絞る。

## 目次

- [0. 読む前に](#0-読む前に)
- [1. `ADM.v`](#1-admv)
- [2. `ADMRegions.v`](#2-admregionsv)
- [3. `Assumptions.v`](#3-assumptionsv)
- [付録 A. タクティクの一覧](#付録-a-タクティクの一覧)
- [付録 B. 名前の索引](#付録-b-名前の索引)

## 0. 読む前に

### 0.1 全体の流れ

`ADM.v` は、次の順に進む。

```text
init, step               遷移系の定義                                  1.6〜1.9節
   │
reachable                到達可能な状態                                1.10節
   │
Inv                      13条件の不変条件                              1.11節
   │   inv_init          初期状態で成り立つ                            1.13節
   │   inv_step          どの遷移でも保たれる（p_l1a 〜 p_l10）        1.14節
   ▼
inv_reachable            到達可能なすべての状態で Inv が成り立つ       1.15節
   ├── L1 〜 L10、E1_Confidentiality       状態についての定理          1.16節
   └── enter_from_validation               進入は検証の段階からだけ    1.17節
          ├── E1_RevokedBeforeEnter        進入時の E1
          └── E2_Integrity                 E2
```

帰納法を使うのは `inv_reachable`（到達可能性についての帰納法）だけである。それより下の定理は、`Inv` の条件を組み合わせて導く。

`ADMRegions.v` は、`ADM.v` の状態に領域の配置を加え、同じ形（遷移、到達可能性、帰納法）で K1 を示し、そこから K2 などを導く。

### 0.2 Rocq の書き方（最小限）

文（コマンド）はピリオドで終わる。この3ファイルで使うコマンドは次のとおり。

| 書き方 | 意味 |
|---|---|
| `Section X.` 〜 `End X.` | 範囲を区切る。中で宣言した `Variable`・`Hypothesis` は、`End` の後、それを使う定義と定理の引数（「すべての〜について」）になる |
| `Variable x : T.`、`Hypothesis H : P.` | セクションの間だけ固定するパラメータ。2つは同じ命令で、命題には `Hypothesis` を使う習慣がある |
| `Inductive T := c1 \| c2.` | 帰納的に定める型。列挙型にも、規則の集まりで定める関係にも使う |
| `Record R := mk { f : T; … }.` | フィールドを持つ型。`mk` で値を作り、`f r` でフィールドを取り出す |
| `Definition f x := e.` | 関数や述語の定義 |
| `Let x := e.` | セクションの中だけで使う定義 |
| `Local Notation a := e.` | 略記 |
| `Ltac t := ….` | タクティク（証明の手順）の定義 |
| `Lemma n : P.`、`Theorem n : P.` | 命題 `P` に名前 `n` を付けて、証明を始める。2つは同じ命令である |
| `Proof.` 〜 `Qed.` | 証明。中身はタクティクの列で、`Qed` のときに Rocq の核が証明全体を検査する |
| `From L Require Import M.` | 別のファイル `M` を読み込む |
| `Print Assumptions n.` | 定理 `n` が依存する公理を表示する |
| `(* … *)`、`(** … *)` | コメント。後者は文書用で、`[…]` は名前の引用 |

式に出てくる記号は次のとおり。

| 書き方 | 意味 |
|---|---|
| `forall x : T, P`、`exists x, P` | すべての `x` について `P`、ある `x` について `P` |
| `P -> Q`、`P /\ Q`、`P \/ Q`、`~ P`、`P <-> Q` | ならば、かつ、または、でない、同値 |
| `x = y`、`x <> y` | 等しい、等しくない（`x <> y` は `~ (x = y)`、つまり `x = y -> False`） |
| `fun x => e` | 関数 |
| `f x y` | 関数 `f` に `x`、`y` を渡す。`state s e` は「状態 `s` での `e` の `state`」と読む |
| `match x with c1 => a \| c2 => b end` | `x` の形による場合分け |
| `option T`、`Some x`、`None` | 「`T` の値、またはなし」 |
| `{P} + {Q}` | `P` の証明か `Q` の証明のどちらかを返す値の型。`if d then a else b` で分岐できる |
| `A * B`、`(a, b)`、`fst`、`snd` | 組と、その第1・第2成分 |
| `proj1 H`、`proj2 H` | `H : P /\ Q` から `P`、`Q` を取り出す |
| `eq_refl`、`Logic.I` | `x = x` の証明、`True` の証明 |

証明の中では、Rocq は「ゴール」を持つ。ゴールは、仮定の並びと、示すべき結論からなる。タクティクはゴールを書き換えるか、いくつかのゴールに分けるか、解決する。個々のタクティクの意味は、使う場所で説明し、付録 A にまとめる。

## 1. `ADM.v`

| 行 | 内容 | 節 |
|---|---|---|
| 1〜21 | ファイル冒頭のコメント | 1.1 |
| 23〜35 | パラメータ | 1.2 |
| 37〜51 | 列挙型 | 1.3 |
| 53〜66 | 状態 `St` | 1.4 |
| 68〜98 | 補助の関数 | 1.5 |
| 100〜104 | 初期状態 `init` | 1.6 |
| 106〜186 | 遷移後の状態 `do_*` | 1.7 |
| 188〜190 | 敵対者 `Adversarial` | 1.8 |
| 192〜246 | 遷移関係 `step` | 1.9 |
| 248〜251 | 到達可能性 `reachable` | 1.10 |
| 253〜300 | 不変条件 `Inv` | 1.11 |
| 302〜388 | 証明の自動化（`Ltac`） | 1.12 |
| 390〜395 | `inv_init` | 1.13 |
| 397〜484 | 保存（`p_l1a` 〜 `p_l10`、`inv_step`） | 1.14 |
| 486〜492 | `inv_reachable` | 1.15 |
| 494〜604 | 状態の性質（L1〜L10、E1） | 1.16 |
| 606〜682 | 遷移の性質（進入時の E1、E2） | 1.17 |
| 684 | セクションの終わり | 1.18 |

### 1.1 ファイル冒頭のコメント

**`ADM.v` 1〜21 行**

```coq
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
```

コメントが述べていることは次のとおり。

- ADM は、エンクレーブがホストと共有できるメモリ領域である。SM が PMP で保護し、エンクレーブに入る前に内容を検証する。
- SM、エンクレーブ、敵対者の動きを遷移系として書き、到達可能なすべての状態について E1（機密性）と E2（完全性）を証明する。E2 の2つの場合は、すべての場合を尽くす。
- 証明は帰納的な不変条件 `Inv` による。その条件 `i_l1a` 〜 `i_l10` が中間の性質 L1〜L10 を与え、E1 と E2 はそこから導く。
- 定理は、hart とエンクレーブの数、ADM の内容とメタデータ、検証の述語 `WF` によらず成り立つ。

### 1.2 パラメータ

**`ADM.v` 23 行**

```coq
Section ADM.
```

セクション `ADM` を始める。終わりは 684 行である。この間で宣言するパラメータは、セクションを閉じると各定理の「すべての〜について」になる（1.18節）。

**`ADM.v` 25〜29 行**

```coq
(** Harts, enclave IDs, ADM contents and metadata.  Only decidable equality
    on harts and on enclave IDs is assumed. *)
Variables Hart EID Data Meta : Type.
Hypothesis hart_eq_dec : forall x y : Hart, {x = y} + {x <> y}.
Hypothesis eid_eq_dec : forall x y : EID, {x = y} + {x <> y}.
```

| 名前 | 意味 |
|---|---|
| `Hart` | hart の型 |
| `EID` | エンクレーブ ID の型 |
| `Data` | ADM の内容の型 |
| `Meta` | メタデータの型 |
| `hart_eq_dec` | 2つの hart が等しいかどうかを判定する関数。`{x = y} + {x <> y}` は、「等しい」の証明か「等しくない」の証明のどちらかを返すことを表す |
| `eid_eq_dec` | エンクレーブ ID についての同じもの |

4つの型は任意である。要素がいくつあるか、有限かどうかも仮定しない。仮定するのは、hart とエンクレーブ ID について、等しいかどうかを判定できることだけである。この判定は、関数を1点だけ書き換える `updE`、`updH`（1.5節）で使う。`Data` と `Meta` には何も仮定しない。

**`ADM.v` 31〜35 行**

```coq
(** The contents of a zeroed ADM. *)
Variable Zero : Data.
(** [WF d m]: the contents [d] pass validation against the metadata [m].
    No proof depends on what [WF] says. *)
Variable WF : Data -> Meta -> Prop.
```

| 名前 | 意味 |
|---|---|
| `Zero` | ゼロ化した ADM の内容。`Data` の要素を1つ固定する |
| `WF` | 検証の述語。`WF d m` は「内容 `d` がメタデータ `m` に対する検証を通る」と読む。中身は与えない |

`WF` は `MODEL.pdf` 6.2節の構造述語に当たるが、ここでは中身のない記号である。証明は `WF` が何であるかを使わないので、定理はどんな検証関数についても成り立つ。

### 1.3 列挙型

**`ADM.v` 37〜51 行**

```coq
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
```

6つの型を定める。`A | B | C` は、値が `A`、`B`、`C` のどれかであることを表す。

| 型 | 値 | 意味 |
|---|---|---|
| `EState` | `INVALID`、`FRESH`、`RUNNING`、`STOPPED`、`DESTROYING` | エンクレーブのライフサイクルの状態。存在しない、作成直後、実行中（進入の処理中を含む）、停止中、破棄中 |
| `Share` | `SH_NONE`、`SH_RONLY`、`SH_RW` | 共有状態。エンクレーブがホストに与える権限（なし、読み出しのみ、読み書き） |
| `Perm` | `P_NONE`、`P_R`、`P_RW` | PMP の権限。実行権限を表す値はない（R9、X1） |
| `Phase` | `IDLE`、`REVOKING`、`VALIDATING`、`ZEROED` | SM の処理の進行。処理なし、権限の回収中、検証中、破棄でゼロ化済み |
| `StopKind` | `K_none`、`K_share_none`、`K_share_ro`、`K_share_rw`、`K_invol`、`K_exit` | 直近の停止の種類。停止なし（作成直後）、共有なしの停止、読み出しのみの共有、読み書きの共有、割り込みによる停止、exit |
| `Ctx` | `Host`、`Enc e`、`Sm e` | hart の文脈。ホスト、エンクレーブ `e` を実行中、`e` に入るための SM の処理中 |

`Ctx` の `Enc` と `Sm` は引数 `e : EID` を取る。`Enc e1 = Enc e2` なら `e1 = e2` であり、`Host`、`Enc _`、`Sm _` は互いに等しくない。証明はこの2つの事実をよく使う（`congruence`、`injection`）。

### 1.4 状態

**`ADM.v` 53〜66 行**

```coq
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
```

状態 `St` は 11 個のフィールドの組である。`mkSt` は 11 個の値からこの組を作る関数で、引数の順序はフィールドの順序と同じである。フィールド名は取り出しの関数になる。たとえば `state s e` は、状態 `s` でのエンクレーブ `e` のライフサイクルの状態である。

| # | フィールド | 型 | 意味 |
|---|---|---|---|
| 1 | `state` | `EID -> EState` | 各エンクレーブのライフサイクルの状態 |
| 2 | `share` | `EID -> Share` | 各エンクレーブの共有状態 |
| 3 | `meta` | `EID -> option Meta` | SM が次の検証に使うメタデータ。`None` は「なし」 |
| 4 | `phase` | `EID -> Phase` | SM の処理の進行 |
| 5 | `runner` | `EID -> option Hart` | エンクレーブを実行中、または進入の処理中の hart。`None` は「なし」 |
| 6 | `ctx` | `Hart -> Ctx` | 各 hart の文脈 |
| 7 | `pmp` | `EID -> Hart -> Perm` | `pmp s e h` は、hart `h` が S/U モードでエンクレーブ `e` の ADM に持つ権限 |
| 8 | `mem` | `EID -> Data` | 各エンクレーブの ADM の内容 |
| 9 | `lastStop` | `EID -> StopKind` | 直近の停止の種類 |
| 10 | `sentMeta` | `EID -> option Meta` | 正当な出所（作成時の引数、またはエンクレーブ自身の RW 共有つきの停止）から渡されたメタデータ |
| 11 | `snap` | `EID -> Data` | 直近の停止の時点の ADM の内容 |

9〜11 は補助変数（原文のコメントで auxiliary state）である。性質を述べるためだけにあり、SM の実装に対応する値はない。遷移の前提（1.9節）は 9〜11 を読まないので、補助変数がモデルの動きを変えることはない。

フィールドがすべて関数なので、状態は「エンクレーブごと」「hart ごと」の表の集まりである。型 `EID`、`Hart` が任意なので、表の大きさも任意である。

### 1.5 補助の関数

**`ADM.v` 68〜72 行**

```coq
(** [f] with its value at [e] (at [h]) replaced by [v]. *)
Definition updE {A} (f : EID -> A) (e : EID) (v : A) : EID -> A :=
  fun x => if eid_eq_dec x e then v else f x.
Definition updH {A} (f : Hart -> A) (h : Hart) (v : A) : Hart -> A :=
  fun x => if hart_eq_dec x h then v else f x.
```

`updE f e v` は、関数 `f` の `e` での値だけを `v` に変えた関数である。`x` が `e` と等しければ `v`、そうでなければ元の `f x` を返す。`updH` は hart についての同じものである。等しいかどうかの判定に `eid_eq_dec`、`hart_eq_dec` を使う。`{A}` は、値の型 `A` を Rocq が推論することを表す。

遷移後の状態（1.7節）は、すべてこの2つで書く。証明では、`updE` を展開して `x = e` の場合と `x <> e` の場合に分ける（1.12節の `cases`）。

**`ADM.v` 74〜76 行**

```coq
(** The permission that a sharing state grants. *)
Definition HostPerm (sh : Share) : Perm :=
  match sh with SH_NONE => P_NONE | SH_RONLY => P_R | SH_RW => P_RW end.
```

`HostPerm` は、共有状態を、それがホストに許す権限に対応させる。`SH_NONE` は `P_NONE`、`SH_RONLY` は `P_R`、`SH_RW` は `P_RW` である。

**`ADM.v` 78〜86 行**

```coq
(** The order [P_NONE <= P_R <= P_RW]. *)
Definition PermLeq (p q : Perm) : Prop :=
  match p, q with
  | P_NONE, _ => True
  | P_R, P_NONE => False
  | P_R, _ => True
  | P_RW, P_RW => True
  | P_RW, _ => False
  end.
```

`PermLeq p q` は権限の順序 `p ≤ q` である。順序は `P_NONE < P_R < P_RW` である。`match p, q with` は2つの値の組による場合分けで、上の行から順に当てはめる。`_` は「何でも」を表す。

| 行 | `p` | `q` | 値 | 理由 |
|---|---|---|---|---|
| 81 | `P_NONE` | 何でも | `True` | `P_NONE` は最小 |
| 82 | `P_R` | `P_NONE` | `False` | `P_R` は `P_NONE` より大きい |
| 83 | `P_R` | それ以外 | `True` | `P_R ≤ P_R`、`P_R ≤ P_RW` |
| 84 | `P_RW` | `P_RW` | `True` | |
| 85 | `P_RW` | それ以外 | `False` | `P_RW` は最大 |

`PermLeq` は定理 L5 と E1 の主張でだけ使う。不変条件では、同じ内容を等式と不等式で書く（1.11節の `i_l5`）。

**`ADM.v` 88〜90 行**

```coq
(** Validation against optional metadata; it fails when there is none. *)
Definition WFo (d : Data) (m : option Meta) : Prop :=
  match m with Some m => WF d m | None => False end.
```

`WFo` は、`WF` を「メタデータがないかもしれない」場合に広げたものである。メタデータが `Some m` なら `WF d m`、`None` なら `False` である。つまり、メタデータがなければ検証は通らない。

**`ADM.v` 92〜98 行**

```coq
(** The kind of a stop with sharing state [sh]. *)
Definition kind_of (sh : Share) : StopKind :=
  match sh with
  | SH_NONE => K_share_none
  | SH_RONLY => K_share_ro
  | SH_RW => K_share_rw
  end.
```

`kind_of` は、共有つきの停止の種類を、指定した共有状態から決める。`SH_NONE` は `K_share_none`、`SH_RONLY` は `K_share_ro`、`SH_RW` は `K_share_rw` である。

### 1.6 初期状態

**`ADM.v` 100〜104 行**

```coq
(** Initial state: no enclave exists and no hart has a permission. *)
Definition init : St :=
  mkSt (fun _ => INVALID) (fun _ => SH_NONE) (fun _ => None) (fun _ => IDLE)
       (fun _ => None) (fun _ => Host) (fun _ _ => P_NONE) (fun _ => Zero)
       (fun _ => K_none) (fun _ => None) (fun _ => Zero).
```

`init` は初期状態である。`mkSt` に 11 個の値を、フィールドの順に渡す。`fun _ => v` は、引数によらず `v` を返す関数である。

| # | フィールド | 初期値 | 意味 |
|---|---|---|---|
| 1 | `state` | `fun _ => INVALID` | どのエンクレーブも存在しない |
| 2 | `share` | `fun _ => SH_NONE` | 共有なし |
| 3 | `meta` | `fun _ => None` | メタデータなし |
| 4 | `phase` | `fun _ => IDLE` | SM の処理なし |
| 5 | `runner` | `fun _ => None` | 実行 hart なし |
| 6 | `ctx` | `fun _ => Host` | どの hart もホストの文脈 |
| 7 | `pmp` | `fun _ _ => P_NONE` | どの hart も、どの ADM にも権限がない |
| 8 | `mem` | `fun _ => Zero` | 内容はゼロ |
| 9 | `lastStop` | `fun _ => K_none` | 停止の記録なし |
| 10 | `sentMeta` | `fun _ => None` | 渡されたメタデータなし |
| 11 | `snap` | `fun _ => Zero` | 停止時の内容の記録はゼロ |

### 1.7 遷移後の状態

**`ADM.v` 106〜109 行**

```coq
(** ** Post-states of the transitions

    Each function builds the state after a transition from the state [s]
    before it.  The guards are in [step] below. *)
```

ここから 186 行までは、各遷移の「遷移後の状態」を、遷移前の状態 `s` から作る関数である。どれも `mkSt` に 11 個の値を渡す。値が `state s` のように元のフィールドそのままなら、そのフィールドは変わらない。`updE (state s) e v` なら、エンクレーブ `e` の値だけが `v` になる。

これらの関数は「どう変わるか」だけを書く。「いつ起きてよいか」（前提）は `step`（1.9節）が書く。

#### `do_create`（作成）

**`ADM.v` 111〜115 行**

```coq
Definition do_create (s : St) (e : EID) (d : Data) (m0 : Meta) : St :=
  mkSt (updE (state s) e FRESH) (updE (share s) e SH_RW)
       (updE (meta s) e (Some m0)) (phase s) (runner s) (ctx s)
       (updE (pmp s) e (fun _ => P_NONE)) (updE (mem s) e d)
       (updE (lastStop s) e K_none) (updE (sentMeta s) e (Some m0)) (snap s).
```

`do_create s e d m0` は、エンクレーブ `e` を、ADM の初期内容 `d` とメタデータ `m0` で作った後の状態である。最初の関数なので、11 個の引数をすべて示す。

| # | フィールド | 渡している値 | 遷移後 |
|---|---|---|---|
| 1 | `state` | `updE (state s) e FRESH` | `e` は `FRESH` |
| 2 | `share` | `updE (share s) e SH_RW` | `e` の共有状態は `SH_RW` |
| 3 | `meta` | `updE (meta s) e (Some m0)` | `e` のメタデータは `m0` |
| 4 | `phase` | `phase s` | 変わらない |
| 5 | `runner` | `runner s` | 変わらない |
| 6 | `ctx` | `ctx s` | 変わらない |
| 7 | `pmp` | `updE (pmp s) e (fun _ => P_NONE)` | `e` の ADM への権限は、どの hart も `P_NONE` |
| 8 | `mem` | `updE (mem s) e d` | `e` の ADM の内容は `d` |
| 9 | `lastStop` | `updE (lastStop s) e K_none` | 停止の記録なし |
| 10 | `sentMeta` | `updE (sentMeta s) e (Some m0)` | 正当な出所からのメタデータは `m0` |
| 11 | `snap` | `snap s` | 変わらない |

設計要件 R1 に当たる。共有状態を `SH_RW` にするのは、ADM の初期内容をホストが用意するからである。こうしておくと、最初の実行の前に必ず検証が行われる（1.9節の `S_ValidatePass`）。

以下の関数では、変わるフィールドだけを示す。

#### `do_begin`（実行・再開の要求）

**`ADM.v` 117〜122 行**

```coq
(** Hart [h] asks to run ([p = VALIDATING]) or to resume ([p = REVOKING])
    enclave [e], and becomes its runner inside the SM. *)
Definition do_begin (s : St) (h : Hart) (e : EID) (p : Phase) : St :=
  mkSt (updE (state s) e RUNNING) (share s) (meta s) (updE (phase s) e p)
       (updE (runner s) e (Some h)) (updH (ctx s) h (Sm e)) (pmp s) (mem s)
       (lastStop s) (sentMeta s) (snap s).
```

`do_begin s h e p` は、hart `h` がエンクレーブ `e` の実行または再開を要求した後の状態である。2つの要求に共通の部分で、違いは引数 `p`（次の段階）だけである。実行の要求では `p = VALIDATING`、再開の要求では `p = REVOKING` を渡す。

| # | フィールド | 遷移後 |
|---|---|---|
| 1 | `state` | `e` は `RUNNING` |
| 4 | `phase` | `e` は `p` |
| 5 | `runner` | `e` の実行 hart は `h`（`Some h`） |
| 6 | `ctx` | `h` の文脈は `Sm e`（`e` に入るための SM の処理中） |

設計要件 R2 に当たる。この時点では、まだエンクレーブの中に入っていない。`state` は `RUNNING` になるが、hart の文脈は `Sm e` である。

#### `do_revoke_step`、`do_revoke_done`（回収）

**`ADM.v` 124〜127 行**

```coq
Definition do_revoke_step (s : St) (h : Hart) (e : EID) : St :=
  mkSt (state s) (share s) (meta s) (phase s) (runner s) (ctx s)
       (updE (pmp s) e (updH (pmp s e) h P_NONE)) (mem s)
       (lastStop s) (sentMeta s) (snap s).
```

`do_revoke_step s h e` は、hart `h` が持つ `e` の ADM への権限を取り上げた後の状態である。変わるのは `pmp` だけである。`updE (pmp s) e (updH (pmp s e) h P_NONE)` は、`e` の行のうち `h` の欄だけを `P_NONE` にする。

**`ADM.v` 129〜131 行**

```coq
Definition do_revoke_done (s : St) (e : EID) : St :=
  mkSt (state s) (share s) (meta s) (updE (phase s) e VALIDATING) (runner s)
       (ctx s) (pmp s) (mem s) (lastStop s) (sentMeta s) (snap s).
```

`do_revoke_done s e` は、回収を終えて検証の段階に進んだ後の状態である。変わるのは `phase` だけで、`e` は `VALIDATING` になる。

2つで設計要件 R3 に当たる。回収を hart ごとの遷移に分けているので、「一部の hart だけ権限が残っている」状態もモデルに現れる。

#### `do_validate_pass`（検証を通って進入）

**`ADM.v` 133〜138 行**

```coq
(** Hart [h] enters enclave [e].  The contents are left as they are. *)
Definition do_validate_pass (s : St) (e : EID) (h : Hart) : St :=
  mkSt (state s) (updE (share s) e SH_NONE) (updE (meta s) e None)
       (updE (phase s) e IDLE) (runner s) (updH (ctx s) h (Enc e))
       (updE (pmp s) e (updH (pmp s e) h P_RW)) (mem s)
       (lastStop s) (sentMeta s) (snap s).
```

`do_validate_pass s e h` は、検証を通り、hart `h` がエンクレーブ `e` に入った後の状態である。

| # | フィールド | 遷移後 |
|---|---|---|
| 2 | `share` | `e` の共有状態は `SH_NONE` |
| 3 | `meta` | `e` のメタデータは `None`（使い終えたので消す） |
| 4 | `phase` | `e` は `IDLE` |
| 6 | `ctx` | `h` の文脈は `Enc e`（エンクレーブの中） |
| 7 | `pmp` | `h` の `e` への権限は `P_RW`。他の hart の欄は変わらない |

設計要件 R4 に当たる。`mem` は `mem s` のままなので、この遷移は ADM の内容を変えない。E2 の「検証した内容のまま渡す」は、ここから来る。

#### `do_validate_fail`（検証の失敗）

**`ADM.v` 140〜144 行**

```coq
Definition do_validate_fail (s : St) (e : EID) (h : Hart) : St :=
  mkSt (updE (state s) e DESTROYING) (share s) (meta s)
       (updE (phase s) e IDLE) (updE (runner s) e None)
       (updH (ctx s) h Host) (pmp s) (mem s)
       (lastStop s) (sentMeta s) (snap s).
```

`do_validate_fail s e h` は、検証に失敗した後の状態である。

| # | フィールド | 遷移後 |
|---|---|---|
| 1 | `state` | `e` は `DESTROYING` |
| 4 | `phase` | `e` は `IDLE` |
| 5 | `runner` | `e` の実行 hart は `None` |
| 6 | `ctx` | `h` の文脈は `Host` |

設計要件 R5 に当たる。エンクレーブには入らず、破棄に進む。`state` が `DESTROYING`、`phase` が `IDLE` なので、続いて起こせるのは `S_DestroyZero`（1.9節）である。

#### `do_stop`（停止）

**`ADM.v` 146〜161 行**

```coq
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
```

`do_stop s h e sh m k` は、hart `h` で実行していたエンクレーブ `e` が停止した後の状態である。`sh` は指定した共有状態、`m` はメタデータ（なければ `None`）、`k` は停止の種類である。3種類の停止（共有つき、割り込み、exit）がこの関数を共有する。

| # | フィールド | 遷移後 |
|---|---|---|
| 1 | `state` | `e` は `STOPPED` |
| 2 | `share` | `e` の共有状態は `sh` |
| 3 | `meta` | `e` のメタデータは `m` |
| 5 | `runner` | `e` の実行 hart は `None` |
| 6 | `ctx` | `h` の文脈は `Host` |
| 7 | `pmp` | 154〜157 行。`sh = SH_NONE` なら、`h` の権限だけを `P_NONE` にする。それ以外（`_` の行）なら、すべての hart の権限を `HostPerm sh` にする |
| 9 | `lastStop` | `e` の直近の停止の種類は `k` |
| 10 | `sentMeta` | 160 行。`sh = SH_RW` なら `m`。それ以外なら変わらない |
| 11 | `snap` | `e` の停止時の内容として、いまの内容 `mem s e` を記録する |

設計要件 R6 に当たる。

- 共有なしの停止で `h` の欄だけを `P_NONE` にすれば足りるのは、実行中は `h` 以外に権限がないからである（L4）。これは定義では仮定せず、不変条件から導く。
- 共有ありの停止では、権限を全 hart に与える。他のエンクレーブを実行中の hart も含む。
- `sentMeta` を更新するのは RW 共有のときだけである。エンクレーブ自身が渡したメタデータなので、正当な出所として記録する。

#### `do_destroy_begin`、`do_destroy_zero`、`do_destroy_free`（破棄）

**`ADM.v` 163〜165 行**

```coq
Definition do_destroy_begin (s : St) (e : EID) : St :=
  mkSt (updE (state s) e DESTROYING) (share s) (meta s) (phase s) (runner s)
       (ctx s) (pmp s) (mem s) (lastStop s) (sentMeta s) (snap s).
```

`do_destroy_begin s e` は、破棄を始めた後の状態である。変わるのは `state` だけで、`e` は `DESTROYING` になる。

**`ADM.v` 167〜170 行**

```coq
Definition do_destroy_zero (s : St) (e : EID) : St :=
  mkSt (state s) (share s) (meta s) (updE (phase s) e ZEROED) (runner s)
       (ctx s) (pmp s) (updE (mem s) e Zero)
       (lastStop s) (sentMeta s) (snap s).
```

`do_destroy_zero s e` は、ADM をゼロ化した後の状態である。`phase` で `e` が `ZEROED` になり、`mem` で `e` の内容が `Zero` になる。

**`ADM.v` 172〜176 行**

```coq
Definition do_destroy_free (s : St) (e : EID) : St :=
  mkSt (updE (state s) e INVALID) (updE (share s) e SH_NONE)
       (updE (meta s) e None) (updE (phase s) e IDLE) (runner s) (ctx s)
       (updE (pmp s) e (fun _ => P_NONE)) (mem s)
       (updE (lastStop s) e K_none) (updE (sentMeta s) e None) (snap s).
```

`do_destroy_free s e` は、領域を解放した後の状態である。

| # | フィールド | 遷移後 |
|---|---|---|
| 1 | `state` | `e` は `INVALID` |
| 2 | `share` | `SH_NONE` |
| 3 | `meta` | `None` |
| 4 | `phase` | `IDLE` |
| 7 | `pmp` | どの hart も `P_NONE` |
| 9 | `lastStop` | `K_none` |
| 10 | `sentMeta` | `None` |

3つで設計要件 R7 に当たる。`MODEL.pdf` 5.1節の Destroy は1つの操作として書いてあるが、ここでは3つの遷移に分ける。ゼロ化と解放の間に他の hart が動く場合も調べるためである。`mem` は解放では変えない。解放の後の内容は、ゼロ化のときに書いた `Zero` か、その後にホストが書いた内容である（L7）。

#### `do_enc_write`、`do_adv_write`（書き込み）

**`ADM.v` 178〜182 行**

```coq
(** A write by the enclave, and one by the adversary.  The post-states are
    the same; the guards differ. *)
Definition do_enc_write (s : St) (e : EID) (d : Data) : St :=
  mkSt (state s) (share s) (meta s) (phase s) (runner s) (ctx s) (pmp s)
       (updE (mem s) e d) (lastStop s) (sentMeta s) (snap s).
```

**`ADM.v` 184〜186 行**

```coq
Definition do_adv_write (s : St) (e : EID) (d : Data) : St :=
  mkSt (state s) (share s) (meta s) (phase s) (runner s) (ctx s) (pmp s)
       (updE (mem s) e d) (lastStop s) (sentMeta s) (snap s).
```

2つは同じ定義で、エンクレーブ `e` の ADM の内容を `d` にする。変わるのは `mem` だけである。前者はエンクレーブ自身の書き込み、後者は敵対者の書き込みで、違いは `step` の前提（誰が、どの権限で書けるか）にある。`d` は任意なので、書き込める者は内容を好きな値にできる。

読み出しは状態を変えないので、遷移としては書かない。機密性（E1）は、読み出しの遷移ではなく、権限 `pmp` について述べる。

#### まとめ：どの関数がどのフィールドを変えるか

| 関数 | `state` | `share` | `meta` | `phase` | `runner` | `ctx` | `pmp` | `mem` | `lastStop` | `sentMeta` | `snap` |
|---|---|---|---|---|---|---|---|---|---|---|---|
| `do_create` | ● | ● | ● | | | | ● | ● | ● | ● | |
| `do_begin` | ● | | | ● | ● | ● | | | | | |
| `do_revoke_step` | | | | | | | ● | | | | |
| `do_revoke_done` | | | | ● | | | | | | | |
| `do_validate_pass` | | ● | ● | ● | | ● | ● | | | | |
| `do_validate_fail` | ● | | | ● | ● | ● | | | | | |
| `do_stop` | ● | ● | ● | | ● | ● | ● | | ● | ●（RW のみ） | ● |
| `do_destroy_begin` | ● | | | | | | | | | | |
| `do_destroy_zero` | | | | ● | | | | ● | | | |
| `do_destroy_free` | ● | ● | ● | ● | | | ● | | ● | ● | |
| `do_enc_write` | | | | | | | | ● | | | |
| `do_adv_write` | | | | | | | | ● | | | |

`share` と `meta` の列に印があるのは、作成、進入、停止、解放の4つだけである。これが設計要件 R8（共有状態とメタデータを変えるのは R1、R4、R6、R7 の操作だけ）に当たる。

### 1.8 敵対者

**`ADM.v` 188〜190 行**

```coq
(** Hart [h] is adversarial with respect to [e]: host, or another enclave. *)
Definition Adversarial (s : St) (h : Hart) (e : EID) : Prop :=
  ctx s h = Host \/ exists e2, e2 <> e /\ ctx s h = Enc e2.
```

`Adversarial s h e` は、状態 `s` で hart `h` がエンクレーブ `e` に対して敵対的であることを表す。`h` がホストの文脈にあるか、`e` と異なるエンクレーブ `e2` を実行中であるかのどちらかである。`e` 自身を実行中の hart と、SM の処理中の hart は含まない。

### 1.9 遷移関係

**`ADM.v` 192〜195 行**

```coq
(** ** Transition relation

    [step s s']: one transition takes [s] to [s'].  Any hart may take the
    next transition, so [step] covers every interleaving. *)
```

**`ADM.v` 197 行**

```coq
Inductive step (s : St) : St -> Prop :=
```

`step s s'` は「状態 `s` から1回の遷移で `s'` になれる」という関係である。`Inductive` で定めるので、下の 15 個の規則（コンストラクタ）のどれかで得られる組だけが `step` を満たす。

各規則は次の形をしている。

```text
| 規則の名前  その規則が使う変数 :
    前提1 -> 前提2 -> … ->
    step s (遷移後の状態)
```

前提がすべて成り立てば、`s` から「遷移後の状態」への遷移がある、と読む。変数（hart、エンクレーブ、内容など）は任意に選べる。どの hart がいつ動くかについての制約はないので、`step` はすべての順序（インターリーブ）を含む。1つの遷移は原子的に起きるものとする。

以下、規則を1つずつ示す。「発行元」は、その遷移を起こす主体である。

#### `S_Create`（作成）

**`ADM.v` 198〜200 行**

```coq
| S_Create h e d m0 :
    ctx s h = Host -> state s e = INVALID ->
    step s (do_create s e d m0)
```

| 項目 | 内容 |
|---|---|
| 変数 | hart `h`、エンクレーブ `e`、初期内容 `d`、メタデータ `m0` |
| 発行元 | ホスト |
| 前提 | `ctx s h = Host`（`h` はホストの文脈）、`state s e = INVALID`（`e` は存在しない） |
| 遷移後 | `do_create s e d m0` |
| 対応 | R1。発行元の制約は K5 |

`d` と `m0` はホストが選ぶ。モデルは、それらが正しいとは仮定しない。

#### `S_RunBegin`、`S_ResumeBegin`（実行・再開の要求）

**`ADM.v` 201〜203 行**

```coq
| S_RunBegin h e :
    ctx s h = Host -> state s e = FRESH ->
    step s (do_begin s h e VALIDATING)
```

| 項目 | 内容 |
|---|---|
| 発行元 | ホスト |
| 前提 | `ctx s h = Host`、`state s e = FRESH`（作成直後） |
| 遷移後 | `do_begin s h e VALIDATING` |
| 対応 | R2 |

作成直後はどの hart にも権限がない（L2）ので、回収を飛ばして検証の段階に進む。

**`ADM.v` 204〜206 行**

```coq
| S_ResumeBegin h e :
    ctx s h = Host -> state s e = STOPPED -> phase s e = IDLE ->
    step s (do_begin s h e REVOKING)
```

| 項目 | 内容 |
|---|---|
| 発行元 | ホスト |
| 前提 | `ctx s h = Host`、`state s e = STOPPED`（停止中）、`phase s e = IDLE` |
| 遷移後 | `do_begin s h e REVOKING` |
| 対応 | R2 |

停止中は共有によってホストが権限を持っているかもしれないので、回収の段階に進む。

#### `S_RevokeStep`、`S_RevokeDone`（回収）

**`ADM.v` 207〜209 行**

```coq
| S_RevokeStep h e :
    phase s e = REVOKING -> pmp s e h <> P_NONE ->
    step s (do_revoke_step s h e)
```

| 項目 | 内容 |
|---|---|
| 発行元 | SM の内部の処理（hart `h` への IPI の適用） |
| 前提 | `phase s e = REVOKING`（回収中）、`pmp s e h <> P_NONE`（`h` に権限が残っている） |
| 遷移後 | `do_revoke_step s h e`（`h` の権限を `P_NONE` にする） |
| 対応 | R3 |

`h` は任意の hart で、文脈についての前提はない。

**`ADM.v` 210〜212 行**

```coq
| S_RevokeDone e :
    phase s e = REVOKING -> (forall h, pmp s e h = P_NONE) ->
    step s (do_revoke_done s e)
```

| 項目 | 内容 |
|---|---|
| 発行元 | SM の内部の処理 |
| 前提 | `phase s e = REVOKING`、`forall h, pmp s e h = P_NONE`（すべての hart で権限がなくなった） |
| 遷移後 | `do_revoke_done s e`（検証の段階に進む） |
| 対応 | R3。「全 hart への適用が終わってから次に進む」は K6 |

この前提があるので、権限が残っている hart がある間は検証が始まらない。

#### `S_ValidatePass`、`S_ValidateFail`（検証）

**`ADM.v` 213〜216 行**

```coq
| S_ValidatePass e h :
    phase s e = VALIDATING -> runner s e = Some h ->
    (share s e <> SH_RW \/ WFo (mem s e) (meta s e)) ->
    step s (do_validate_pass s e h)
```

| 項目 | 内容 |
|---|---|
| 発行元 | SM の内部の処理 |
| 前提 | `phase s e = VALIDATING`（検証の段階）、`runner s e = Some h`（`h` が実行 hart）、`share s e <> SH_RW \/ WFo (mem s e) (meta s e)` |
| 遷移後 | `do_validate_pass s e h`（`h` がエンクレーブに入る） |
| 対応 | R4 |

3つ目の前提が検証である。共有状態が `SH_RW` でなければ、そのまま通る。`SH_RW` なら、いまの内容 `mem s e` が、SM の持つメタデータ `meta s e` に対する検証を通らなければならない。

hart の文脈を `Enc e` にする規則は、この1つだけである（1.17節の `enter_from_validation` で示す）。

**`ADM.v` 217〜220 行**

```coq
| S_ValidateFail e h :
    phase s e = VALIDATING -> runner s e = Some h ->
    share s e = SH_RW -> ~ WFo (mem s e) (meta s e) ->
    step s (do_validate_fail s e h)
```

| 項目 | 内容 |
|---|---|
| 発行元 | SM の内部の処理 |
| 前提 | `phase s e = VALIDATING`、`runner s e = Some h`、`share s e = SH_RW`、`~ WFo (mem s e) (meta s e)`（検証を通らない） |
| 遷移後 | `do_validate_fail s e h`（破棄に進む） |
| 対応 | R5 |

`S_ValidatePass` の3つ目の前提の否定が、この規則の後ろ2つの前提である。

#### `S_StopShare`、`S_StopInvoluntary`、`S_Exit`（停止）

**`ADM.v` 221〜224 行**

```coq
| S_StopShare h e sh m :
    ctx s h = Enc e -> state s e = RUNNING ->
    (sh = SH_RW <-> m <> None) ->
    step s (do_stop s h e sh m (kind_of sh))
```

| 項目 | 内容 |
|---|---|
| 変数 | hart `h`、エンクレーブ `e`、共有状態 `sh`、メタデータ `m`（`option Meta`） |
| 発行元 | エンクレーブ `e` 自身 |
| 前提 | `ctx s h = Enc e`（`h` は `e` を実行中）、`state s e = RUNNING`、`sh = SH_RW <-> m <> None` |
| 遷移後 | `do_stop s h e sh m (kind_of sh)` |
| 対応 | R6。発行元の制約は K5 |

3つ目の前提は、「RW 共有のときは必ずメタデータを渡し、そうでないときは渡さない」を表す。停止の種類は `kind_of sh` で、共有状態から決まる。

**`ADM.v` 225〜227 行**

```coq
| S_StopInvoluntary h e :
    ctx s h = Enc e -> state s e = RUNNING ->
    step s (do_stop s h e SH_NONE None K_invol)
```

| 項目 | 内容 |
|---|---|
| 発行元 | 割り込み（エンクレーブ `e` の実行中に起きる） |
| 前提 | `ctx s h = Enc e`、`state s e = RUNNING` |
| 遷移後 | `do_stop s h e SH_NONE None K_invol`（共有なし、メタデータなし、種類は `K_invol`） |
| 対応 | R6 |

**`ADM.v` 228〜230 行**

```coq
| S_Exit h e :
    ctx s h = Enc e -> state s e = RUNNING ->
    step s (do_stop s h e SH_NONE None K_exit)
```

| 項目 | 内容 |
|---|---|
| 発行元 | エンクレーブ `e` 自身 |
| 前提 | `ctx s h = Enc e`、`state s e = RUNNING` |
| 遷移後 | `do_stop s h e SH_NONE None K_exit` |
| 対応 | R6 |

割り込みと exit は、種類の記録（`K_invol`、`K_exit`）だけが違う。どちらも共有を指定できない。

#### `S_DestroyBegin`、`S_DestroyZero`、`S_DestroyFree`（破棄）

**`ADM.v` 231〜234 行**

```coq
| S_DestroyBegin h e :
    ctx s h = Host -> (state s e = FRESH \/ state s e = STOPPED) ->
    phase s e = IDLE ->
    step s (do_destroy_begin s e)
```

| 項目 | 内容 |
|---|---|
| 発行元 | ホスト |
| 前提 | `ctx s h = Host`、`state s e = FRESH \/ state s e = STOPPED`（作成直後か停止中）、`phase s e = IDLE` |
| 遷移後 | `do_destroy_begin s e` |
| 対応 | R7 |

実行中（`RUNNING`）のエンクレーブは破棄できない。

**`ADM.v` 235〜237 行**

```coq
| S_DestroyZero e :
    state s e = DESTROYING -> phase s e = IDLE ->
    step s (do_destroy_zero s e)
```

| 項目 | 内容 |
|---|---|
| 発行元 | SM の内部の処理 |
| 前提 | `state s e = DESTROYING`、`phase s e = IDLE`（まだゼロ化していない） |
| 遷移後 | `do_destroy_zero s e` |
| 対応 | R7 |

ホストによる破棄（`S_DestroyBegin`）の後にも、検証の失敗（`S_ValidateFail`）の後にも、この規則が続く。

**`ADM.v` 238〜240 行**

```coq
| S_DestroyFree e :
    state s e = DESTROYING -> phase s e = ZEROED ->
    step s (do_destroy_free s e)
```

| 項目 | 内容 |
|---|---|
| 発行元 | SM の内部の処理 |
| 前提 | `state s e = DESTROYING`、`phase s e = ZEROED`（ゼロ化済み） |
| 遷移後 | `do_destroy_free s e` |
| 対応 | R7 |

前提に `ZEROED` があるので、ゼロ化の前に解放されることはない。

#### `S_EncWrite`、`S_AdvWrite`（書き込み）

**`ADM.v` 241〜243 行**

```coq
| S_EncWrite h e d :
    ctx s h = Enc e -> pmp s e h = P_RW ->
    step s (do_enc_write s e d)
```

| 項目 | 内容 |
|---|---|
| 発行元 | エンクレーブ `e` 自身 |
| 前提 | `ctx s h = Enc e`、`pmp s e h = P_RW`（`h` に書き込みの権限がある） |
| 遷移後 | `do_enc_write s e d`（内容を任意の `d` にする） |

**`ADM.v` 244〜246 行**

```coq
| S_AdvWrite h e d :
    Adversarial s h e -> state s e <> INVALID -> pmp s e h = P_RW ->
    step s (do_adv_write s e d).
```

| 項目 | 内容 |
|---|---|
| 発行元 | 敵対者（ホスト、または他のエンクレーブ） |
| 前提 | `Adversarial s h e`（`h` は `e` に対して敵対的）、`state s e <> INVALID`（`e` の ADM がある）、`pmp s e h = P_RW` |
| 遷移後 | `do_adv_write s e d`（内容を任意の `d` にする） |

敵対者が書けるのは、PMP が書き込みを許している hart からだけである。これは仮定 H（PMP が仕様どおりに動き、PMP を経由しない経路がない）をモデルに写したものである。ホストの他の操作（作成、実行、再開、破棄の要求）は、上の `S_Create` などで任意の引数について表されている。

### 1.10 到達可能性

**`ADM.v` 248〜251 行**

```coq
(** The states reachable from [init]. *)
Inductive reachable : St -> Prop :=
| R_init : reachable init
| R_step s s' : reachable s -> step s s' -> reachable s'.
```

`reachable s` は、状態 `s` が初期状態から 0 回以上の遷移で到達できることを表す。規則は2つである。

| 規則 | 内容 |
|---|---|
| `R_init` | `init` は到達可能である |
| `R_step` | `s` が到達可能で、`step s s'` なら、`s'` も到達可能である |

`Inductive` で定めるので、この2つで得られる状態だけが到達可能である。したがって、到達可能な状態についての主張は、規則についての帰納法（`init` で成り立ち、`step` で保たれる）で示せる。

### 1.11 不変条件

**`ADM.v` 253〜257 行**

```coq
(** ** Inductive invariant

    Every clause is in prenex form so that the proof automation can
    instantiate it at every enclave and hart in sight.  The theorems L1-L10
    are derived from these clauses further below. *)
```

コメントは、不変条件のどの条件も「冠頭形」（`forall` がすべて先頭にある形）で書くと述べる。自動化のタクティク `inst`（1.12節）が、文脈にあるすべてのエンクレーブと hart を `forall` に当てはめるので、その形にしておく。定理 L1〜L10 は、後で（1.16節）これらの条件から導く。

**`ADM.v` 259〜261 行**

```coq
(** The stops that grant no write access. *)
Definition KeepKind (k : StopKind) : Prop :=
  k = K_share_none \/ k = K_share_ro \/ k = K_invol \/ k = K_exit.
```

`KeepKind k` は、停止の種類 `k` が「書き込みを許さない」ものであることを表す。共有なしの停止、読み出しのみの共有、割り込み、exit の4つである。残りの `K_none`（作成直後）と `K_share_rw`（RW 共有）は、ホストが内容を書けた可能性がある場合である。

**`ADM.v` 263〜270 行**

```coq
Record Inv (s : St) : Prop := {
  (* L1: the hart that runs or enters an enclave *)
  i_l1a : forall e h, ctx s h = Enc e \/ ctx s h = Sm e -> runner s e = Some h;
  i_l1b : forall e h, runner s e = Some h ->
            state s e = RUNNING /\
            ((phase s e = IDLE /\ ctx s h = Enc e) \/
             ((phase s e = REVOKING \/ phase s e = VALIDATING) /\
              ctx s h = Sm e));
```

`Inv s` は、状態 `s` が不変条件を満たすことを表す。`Record … : Prop` は、13 個の条件（フィールド）をすべて満たすという命題を定める。フィールド名は、`Inv s` の証明から条件を取り出す関数になる。たとえば `HI : Inv s` なら、`i_l2 s HI` は条件 L2 の証明（`forall e h, state s e = FRESH -> pmp s e h = P_NONE`）である。

| 条件 | 内容 |
|---|---|
| `i_l1a` | hart `h` の文脈が `Enc e` か `Sm e` なら、`e` の実行 hart は `h` である |
| `i_l1b` | `e` の実行 hart が `h` なら、`e` は `RUNNING` であり、次のどちらかである。(1) 処理なし（`IDLE`）で、`h` の文脈は `Enc e`。(2) 回収中か検証中で、`h` の文脈は `Sm e` |

2つで L1 をなす。`i_l1a` は hart の文脈から実行 hart を、`i_l1b` は実行 hart から状態と段階を決める。ここから、たとえば次が従う。

- 1つのエンクレーブを実行している hart は高々1つである（実行 hart は1つしか記録できない）。
- `h` がエンクレーブ `e` の中にいる（`Enc e`）なら、`e` の段階は `IDLE` である。回収中や検証中に、エンクレーブは動いていない。

**`ADM.v` 271〜281 行**

```coq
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
```

| 条件 | 内容 |
|---|---|
| `i_l2` | 作成直後（`FRESH`）は、どの hart にも権限がない |
| `i_l3` | 検証中（`VALIDATING`）は、どの hart にも権限がない |
| `i_l4` | `h` が `e` を実行中なら、`h` の権限は `P_RW` で、`h` と異なる `h2` には権限がない |
| `i_l5` | `e` を実行していない hart `h` について、`e` が存在するなら、(1) 権限があれば共有状態は `SH_NONE` でない。(2) 権限が `P_RW` なら共有状態は `SH_RW` である |
| `i_l6` | 停止中で、直近の停止が割り込みか exit なら、共有状態は `SH_NONE` で、どの hart にも権限がない |

`i_l5` は、`PermLeq (pmp s e h) (HostPerm (share s e))` を等式と不等式で書いたものである。権限と共有状態の 3 × 3 = 9 通りのうち、(1) が「権限 `P_R` 以上、共有 `SH_NONE`」の2通りを、(2) が「権限 `P_RW`、共有 `SH_RONLY`」の1通りを除く。除かれる3通りは、`PermLeq` が `False` になる3通りと同じである。この形にしておくと、自動化が `congruence`（等式の推論）だけで扱える。

`i_l4` は、`h2` の `forall` を先頭に出してある（冠頭形）。定理 L4 では、`MODEL.pdf` と同じ `forall h2` が内側にある形に戻す。

**`ADM.v` 282〜283 行**

```coq
  (* L7: the contents after zeroing *)
  i_l7 : forall e, phase s e = ZEROED -> share s e <> SH_RW -> mem s e = Zero;
```

| 条件 | 内容 |
|---|---|
| `i_l7` | ゼロ化済み（`ZEROED`）で、共有状態が `SH_RW` でなければ、内容は `Zero` である |

`SH_RW` を除くのは、RW 共有のまま破棄されると、ゼロ化から解放までの間にホストが書けるからである。そのとき残るのは、ホスト自身が書いた内容である。

**`ADM.v` 284〜292 行**

```coq
  (* L8: the sharing state follows the most recent stop *)
  i_l8a : forall e, state s e = FRESH -> lastStop s e = K_none;
  i_l8b : forall e,
            state s e = FRESH \/ state s e = STOPPED \/
            (state s e = RUNNING /\ phase s e <> IDLE) ->
            lastStop s e = K_none \/ lastStop s e = K_share_rw ->
            share s e = SH_RW;
  i_l8c : forall e, state s e = STOPPED \/ state s e = RUNNING ->
            KeepKind (lastStop s e) -> share s e <> SH_RW;
```

| 条件 | 内容 |
|---|---|
| `i_l8a` | 作成直後（`FRESH`）なら、停止の記録は `K_none` である |
| `i_l8b` | `e` が作成直後、停止中、または実行・再開の処理中（`RUNNING` で `IDLE` でない）で、直近の停止が `K_none` か `K_share_rw` なら、共有状態は `SH_RW` である |
| `i_l8c` | `e` が停止中か `RUNNING` で、直近の停止が書き込みを許さないもの（`KeepKind`）なら、共有状態は `SH_RW` でない |

3つで L8 をなす。`i_l8b` が中心で、「ホストが書けた可能性があるなら、エンクレーブに入るまで共有状態は `SH_RW` のままである」ことを述べる。共有状態が `SH_RW` なら、`S_ValidatePass` は検証を通った内容でしか進入させない。したがって検証は省かれない。`i_l8a` と `i_l8c` は、他の条件が遷移で保たれることを示すために要る（1.14節）。

**`ADM.v` 293〜295 行**

```coq
  (* L9: the metadata *)
  i_l9 : forall e, share s e = SH_RW -> state s e <> INVALID ->
           meta s e = sentMeta s e;
```

| 条件 | 内容 |
|---|---|
| `i_l9` | 共有状態が `SH_RW` で、`e` が存在するなら、SM の持つメタデータは、正当な出所から渡されたもの（`sentMeta`）と等しい |

検証に使うメタデータが、古いものや、出所の違うものにすり替わっていないことを述べる。

**`ADM.v` 296〜300 行**

```coq
  (* L10: the contents while no write access is granted *)
  i_l10 : forall e,
            state s e = STOPPED \/ (state s e = RUNNING /\ phase s e <> IDLE) ->
            KeepKind (lastStop s e) -> mem s e = snap s e
}.
```

| 条件 | 内容 |
|---|---|
| `i_l10` | `e` が停止中、または再開の処理中で、直近の停止が書き込みを許さないものなら、内容は停止時の内容（`snap`）と等しい |

300 行の `}.` で `Inv` の定義が終わる。条件は全部で 13 個である（L1 が2つ、L8 が3つ、ほかは1つずつ）。

L1〜L10 を1つずつ別々に証明せず、1つの `Inv` にまとめるのは、ある条件が遷移で保たれることを示すのに、遷移前の状態についての他の条件が要るからである（1.14節）。

### 1.12 証明の自動化

**`ADM.v` 302 行**

```coq
(** ** Proof automation *)
```

ここから 388 行までは、証明の手順（タクティク）の定義である。定理ではないので、ここに誤りがあっても、間違った定理が証明されることはない。タクティクが作った証明は、`Qed` のときに Rocq の核が検査する。タクティクが不十分なら、証明が通らないだけである。

8つのタクティクを定める。最後の `crush` が、他の7つを順に呼ぶ。

| タクティク | 役割 |
|---|---|
| `pose_new` | 同じ仮定がまだなければ、仮定を加える |
| `inst` | `forall` で始まる仮定を、文脈にあるエンクレーブと hart に当てはめる |
| `leaf` | 等式、不等式、`/\`、`\/` でできた小さな命題を証明する |
| `fwd` | 仮定を分解し、前提が示せる `->` を前に進める |
| `cases` | `x = e` かどうかで場合分けする |
| `unfold_all` | 定義を展開する |
| `fin` | ゴールを閉じる |
| `crush` | 上をまとめたもの |

#### `pose_new`

**`ADM.v` 304〜310 行**

```coq
(* Pose [p] unless a hypothesis of the same type is there already. *)
Ltac pose_new p :=
  let T := type of p in
  lazymatch goal with
  | _ : T |- _ => fail
  | _ => pose proof p
  end.
```

`pose_new p` は、証明 `p` を仮定として文脈に加える。ただし、同じ命題の仮定がすでにあれば何もせずに失敗する。

| 行 | 内容 |
|---|---|
| 306 | `p` が証明している命題を `T` とする |
| 307 | ゴールの形を調べる（`lazymatch` は、最初に合った行だけを試す） |
| 308 | 型が `T` の仮定がすでにあれば、失敗する |
| 309 | なければ、`pose proof p` で `p` を仮定に加える |

同じ仮定を何度も加えないためのものである。これがないと、次の `inst` の繰り返しが止まらない。

#### `inst`

**`ADM.v` 312〜324 行**

```coq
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
```

`inst` は、`forall e : EID, …` の形の仮定 `H` と、文脈にあるエンクレーブ `e0` のすべての組について、`H e0`（`H` の `e` を `e0` にしたもの）を仮定に加える。hart についても同じことをする。新しく加えるものがなくなるまで繰り返す（`repeat`）。

| 行 | 内容 |
|---|---|
| 316 | `forall e : EID, _` の形の仮定 `H` と、型が `EID` の変数 `e0` を探す |
| 317〜319 | `H` の命題が `Prop`（命題）であるときだけ、`pose_new (H e0)` を行う |
| 320〜323 | hart についての同じ処理 |

`Prop` であることを確かめるのは、`eid_eq_dec`（これも `forall x y : EID, …` の形をしている）のような、命題でないものを当てはめないためである。

不変条件を冠頭形で書いた（1.11節）のは、このタクティクのためである。`forall e h, …` に `e0` を当てはめると `forall h, …` になり、これにまた hart を当てはめられる。

#### `leaf`

**`ADM.v` 326〜333 行**

```coq
(* Prove a premise built from equations, disequations, /\ and \/ . *)
Ltac leaf :=
  solve [ assumption | congruence
        | intro; congruence
        | split; leaf
        | left; leaf
        | right; leaf
        | match goal with |- KeepKind _ => unfold KeepKind; leaf end ].
```

`leaf` は、小さな命題を証明する。`solve [ a | b | … ]` は、`a`、`b`、… を順に試し、ゴールを完全に解決できたものを採用する。どれも解決できなければ失敗し、ゴールは元のままである。

| 行 | 試すこと |
|---|---|
| 328 | `assumption`：ゴールと同じ仮定がある。`congruence`：等式と不等式の推論で示せる |
| 329 | `intro; congruence`：ゴールが `A -> B`（`x <> y` を含む）なら、`A` を仮定に移してから `congruence` |
| 330 | `split; leaf`：ゴールが `A /\ B` なら、両方を `leaf` で示す |
| 331、332 | `left; leaf`、`right; leaf`：ゴールが `A \/ B` なら、左か右を `leaf` で示す |
| 333 | ゴールが `KeepKind _` なら、定義を展開してから `leaf` |

`leaf` は、次の `fwd` が「この前提は成り立っているか」を確かめるのに使う。

#### `fwd`

**`ADM.v` 335〜345 行**

```coq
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
```

`fwd` は、仮定から分かることを前向きに導く。適用できる規則がなくなるまで繰り返す。各回の最初に `subst`（`x = y` の形の仮定で変数を置き換える）を試す。

| 行 | 仮定の形 | すること |
|---|---|---|
| 338 | `False` | 矛盾なので、ゴールを閉じる |
| 339 | `A /\ B` | `A` と `B` の2つの仮定に分ける |
| 340 | `exists x, P` | `x` と `P` を取り出す |
| 341 | `A \/ B` | 「`A` の場合」と「`B` の場合」の2つのゴールに分ける |
| 342〜344 | `A -> B` | `A` を `leaf` で示せたら、仮定を `B` に置き換える |

342〜344 行は、`A` を `HA` という名前で示し（`assert … by leaf`）、`H` に渡し（`specialize`）、`HA` を消す。`A` が示せなければ、その仮定はそのまま残る。

`x <> y` は `x = y -> False` なので、`x = y` が示せると仮定が `False` になり、338 行の規則でゴールが閉じる。場合分けで生じた「起こりえない場合」は、こうして消える。

#### `cases`

**`ADM.v` 347〜355 行**

```coq
(* Case analysis on the equality tests of [updE] and [updH]. *)
Ltac cases :=
  repeat match goal with
  | |- context [eid_eq_dec ?a ?b] => destruct (eid_eq_dec a b); try subst
  | |- context [hart_eq_dec ?a ?b] => destruct (hart_eq_dec a b); try subst
  | H : context [eid_eq_dec ?a ?b] |- _ => destruct (eid_eq_dec a b); try subst
  | H : context [hart_eq_dec ?a ?b] |- _ =>
      destruct (hart_eq_dec a b); try subst
  end.
```

`cases` は、ゴールか仮定の中に `eid_eq_dec a b`、`hart_eq_dec a b` があれば、`a = b` の場合と `a <> b` の場合に分ける（`destruct`）。`a = b` の場合は、`subst` で `a` と `b` を同じ変数にする。なくなるまで繰り返す。

| 行 | 探す場所 | 判定 |
|---|---|---|
| 350 | ゴール | エンクレーブ |
| 351 | ゴール | hart |
| 352 | 仮定 | エンクレーブ |
| 353、354 | 仮定 | hart |

`eid_eq_dec`、`hart_eq_dec` は、`updE`、`updH` を展開すると現れる。場合分けの後、`if … then v else f x` は `v` か `f x` になる。

#### `unfold_all`

**`ADM.v` 357〜364 行**

```coq
(* Unfold the post-states and the derived notions. *)
Ltac unfold_all :=
  unfold do_create, do_begin, do_revoke_step, do_revoke_done,
    do_validate_pass, do_validate_fail, do_stop, do_destroy_begin,
    do_destroy_zero, do_destroy_free, do_enc_write, do_adv_write,
    Adversarial, KeepKind, kind_of, HostPerm, iff, not in *;
  cbn [state share meta phase runner ctx pmp mem lastStop sentMeta snap]
    in *.
```

`unfold_all` は、定義を展開する。`in *` は、ゴールとすべての仮定で行うことを表す。

| 行 | 内容 |
|---|---|
| 359〜362 | `do_*` の 12 個の関数、`Adversarial`、`KeepKind`、`kind_of`、`HostPerm`、`iff`（`<->`）、`not`（`~`）を定義に置き換える |
| 363、364 | `cbn [フィールド名 …]` は、フィールドの取り出しだけを計算する。`state (mkSt a b …)` が `a` になる |

`iff` を展開すると `A <-> B` が `(A -> B) /\ (B -> A)` になり、`not` を展開すると `~ A` が `A -> False` になる。どちらも `fwd` が扱える形である。

#### `fin`

**`ADM.v` 366〜370 行**

```coq
(* Close the goal. *)
Ltac fin :=
  try solve [ congruence | assumption | tauto
            | repeat split; congruence
            | intuition congruence ].
```

`fin` は、ゴールを閉じる5つの方法を順に試す。`try` が付いているので、どれも成功しなければ何もしない（失敗にはならない）。

| 試すこと | 内容 |
|---|---|
| `congruence` | 等式と不等式の推論 |
| `assumption` | ゴールと同じ仮定がある |
| `tauto` | 命題論理 |
| `repeat split; congruence` | `/\` を分けてから `congruence` |
| `intuition congruence` | 命題論理で分解してから `congruence` |

ゴールが残った場合、その証明は `Qed` で通らない。したがって、`fin` が黙って何かを見逃すことはない。

#### `crush`

**`ADM.v` 372〜388 行**

```coq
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
```

`crush facts` は、「`Inv` のある条件が、ある遷移で保たれる」というゴールを解く。引数 `facts` は、遷移前の状態についての不変条件を仮定に加えるタクティクである（1.14節で `ltac:(L1a; L1b)` のように渡す）。

| 行 | 内容 |
|---|---|
| 378 | `step _ _` の形の仮定があれば消す。遷移の規則で場合分けした後は、前提が別の仮定として取り出されているので、もう要らない。残すと、遷移後の状態が中に書いてあるので、後の場合分けが増える |
| 379 | 定義を展開し、ゴールの `forall` と `->` を仮定に移す（`intros`） |
| 380〜386 | 共有状態による場合分け。型が `Share` の変数 `sh` があれば、3つの値に分ける（381 行）。ゴールか仮定に `match share s e with …` があれば、`share s e` の値で分ける（382〜385 行。`eqn:?` は、どの値の場合かを等式として残す） |
| 387 | もう一度展開し、`updE`、`updH` も展開して、`cases` で場合分けする |
| 388 | `facts` で不変条件を加え、`inst` で当てはめ、`fwd` で前に進め、`fin` で閉じる |

タクティクを `;` でつなぐと、前のタクティクが作ったすべてのゴールに、後のタクティクを行う。したがって、387 行の場合分けで生じたすべてのゴールについて、388 行が行われる。

##### 例：`i_l3` が `S_RevokeDone` で保たれること

`crush` の動きを、1つの場合で追う。示すのは「遷移後も、検証中ならどの hart にも権限がない」である。最初のゴールは次のとおり。

```text
  HI : Inv s
  Hst : step s (do_revoke_done s e)
  H : phase s e = REVOKING
  H0 : forall h : Hart, pmp s e h = P_NONE
  ============================
  forall (e0 : EID) (h : Hart),
  phase (do_revoke_done s e) e0 = VALIDATING ->
  pmp (do_revoke_done s e) e0 h = P_NONE
```

横線の上が仮定、下が結論である。`H` と `H0` は `S_RevokeDone` の前提である。仮定の名前（`H`、`H0`、…）は Rocq が自動で付ける。

378、379 行（`Hst` を消す、展開、`intros`）の後：

```text
  H : phase s e = REVOKING
  H0 : forall h : Hart, pmp s e h = P_NONE
  H1 : updE (phase s) e VALIDATING e0 = VALIDATING
  ============================
  pmp s e0 h = P_NONE
```

`do_revoke_done` が展開され、`pmp` は変わらないので結論は `pmp s e0 h` になった。`phase` は `e` だけ `VALIDATING` に変わっている。

387 行で `updE` を展開すると、`H1` は次の形になる。

```text
  H1 : (if eid_eq_dec e0 e then VALIDATING else phase s e0) = VALIDATING
```

`cases` が `e0 = e` かどうかで2つのゴールに分ける。

```text
ゴール 1（e0 = e。e0 は e に置き換わる）
  H0 : forall h : Hart, pmp s e h = P_NONE
  H1 : VALIDATING = VALIDATING
  ============================
  pmp s e h = P_NONE

ゴール 2（e0 <> e）
  f : e0 = e -> False
  H1 : phase s e0 = VALIDATING
  ============================
  pmp s e0 h = P_NONE
```

388 行で、`facts`（この補題では `L1a; L1b; L2; L3`）が遷移前の状態 `s` についての4条件を仮定に加え、`inst` がそれらと `H0` を `e`、`e0`、`h` に当てはめる。

- ゴール 1 では、`H0` に `h` を当てはめた `pmp s e h = P_NONE` が仮定に加わる。結論と同じなので、`fin` が閉じる。使ったのは遷移の前提（全 hart の権限がなくなった）である。
- ゴール 2 では、`L3` に `e0`、`h` を当てはめた `phase s e0 = VALIDATING -> pmp s e0 h = P_NONE` が加わる。`fwd` が前提を `H1` から示し、仮定を `pmp s e0 h = P_NONE` に置き換える。`fin` が閉じる。使ったのは遷移前の L3 である（`e` と異なるエンクレーブは、この遷移で変わらない）。

補足：`fwd` の最後の規則は `A -> B` の形の仮定をすべて調べるので、`WF : Data -> Meta -> Prop` にも当たる。`Data` の要素として `Zero` が文脈にあるので、`WF` が `WF Zero` に置き換わることがある（途中の表示で `WF : Meta -> Prop` と見える）。`Inv` の条件は `WF` を含まないので、証明には影響しない。

### 1.13 不変条件は初期状態で成り立つ

**`ADM.v` 390 行**

```coq
(** ** The invariant holds initially and is preserved *)
```

**`ADM.v` 392〜395 行**

```coq
Lemma inv_init : Inv init.
Proof.
  constructor; unfold init, KeepKind; cbn; intros; fin.
Qed.
```

補題 `inv_init` は、初期状態 `init` が不変条件を満たすことを述べる。

| タクティク | 内容 |
|---|---|
| `constructor` | `Inv init` を、13 個の条件のゴールに分ける |
| `unfold init, KeepKind` | `init` と `KeepKind` を定義に置き換える |
| `cbn` | 計算する。`state init e` は `INVALID` に、`ctx init h` は `Host` になる |
| `intros` | `forall` と `->` を仮定に移す |
| `fin` | 閉じる |

13 個のゴールは、どれも計算の後は明らかである。たとえば `i_l2` は `INVALID = FRESH -> P_NONE = P_NONE` になり、`i_l1a` は `Host = Enc e \/ Host = Sm e -> None = Some h` になる。前者は結論が自明で、後者は前提が成り立たない。

### 1.14 不変条件は遷移で保たれる

**`ADM.v` 397〜401 行**

```coq
(** [s'] is one step after a state [s] that satisfies the invariant.
    [p_l1a], ..., [p_l10] are the clauses of the invariant for [s'].  Each
    proof analyses the transition and hands [crush] the clauses it needs
    for [s]. *)
Section Preservation.
```

**`ADM.v` 403〜405 行**

```coq
Variables s s' : St.
Hypothesis HI : Inv s.
Hypothesis Hst : step s s'.
```

セクション `Preservation` を始める。この中では、2つの状態 `s`、`s'` と、2つの仮定を固定する。

| 名前 | 内容 |
|---|---|
| `HI` | 遷移前の状態 `s` は不変条件を満たす |
| `Hst` | `s` から `s'` への遷移がある |

示したいのは `Inv s'` である。`s` が到達可能であることは仮定しない。使えるのは `Inv s` だけである。

**`ADM.v` 407〜420 行**

```coq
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
```

13 個の短いタクティクを定める。`L2` は、`HI` から条件 L2 を取り出して（`i_l2 s HI`）仮定に加える。他も同じである。これらを `crush` の引数 `facts` として渡す。

**`ADM.v` 422〜423 行**

```coq
Lemma p_l1a : forall e h, ctx s' h = Enc e \/ ctx s' h = Sm e -> runner s' e = Some h.
Proof. destruct Hst; crush ltac:(L1a; L1b). Qed.
```

補題 `p_l1a` は、`i_l1a` が遷移後の状態 `s'` で成り立つことを述べる。主張は `Inv` の `i_l1a`（265 行）の `s` を `s'` にしたものである。

証明は2つのタクティクからなる。

| タクティク | 内容 |
|---|---|
| `destruct Hst` | `Hst : step s s'` を、15 個の規則で場合分けする。ゴールは 15 個になり、それぞれで `s'` はその規則の「遷移後の状態」に置き換わり、規則の前提が仮定に加わる |
| `crush ltac:(L1a; L1b)` | 15 個のゴールのそれぞれを `crush` で解く。遷移前の状態については、L1a と L1b を使う |

以下の 12 個の補題も、主張が `Inv` の各条件の `s` を `s'` にしたもので、証明は同じ形である。違うのは、`crush` に渡す条件だけである。

**`ADM.v` 425〜430 行**

```coq
Lemma p_l1b : forall e h, runner s' e = Some h ->
  state s' e = RUNNING /\
  ((phase s' e = IDLE /\ ctx s' h = Enc e) \/
  ((phase s' e = REVOKING \/ phase s' e = VALIDATING) /\
  ctx s' h = Sm e)).
Proof. destruct Hst; crush ltac:(L1a; L1b). Qed.
```

**`ADM.v` 432〜433 行**

```coq
Lemma p_l2 : forall e h, state s' e = FRESH -> pmp s' e h = P_NONE.
Proof. destruct Hst; crush ltac:(L1a; L1b; L2). Qed.
```

**`ADM.v` 435〜436 行**

```coq
Lemma p_l3 : forall e h, phase s' e = VALIDATING -> pmp s' e h = P_NONE.
Proof. destruct Hst; crush ltac:(L1a; L1b; L2; L3). Qed.
```

**`ADM.v` 438〜440 行**

```coq
Lemma p_l4 : forall e h h2, ctx s' h = Enc e ->
  pmp s' e h = P_RW /\ (h2 <> h -> pmp s' e h2 = P_NONE).
Proof. destruct Hst; crush ltac:(L1a; L1b; L3; L4). Qed.
```

**`ADM.v` 442〜445 行**

```coq
Lemma p_l5 : forall e h, ctx s' h <> Enc e -> state s' e <> INVALID ->
  (pmp s' e h <> P_NONE -> share s' e <> SH_NONE) /\
  (pmp s' e h = P_RW -> share s' e = SH_RW).
Proof. destruct Hst; crush ltac:(L1a; L1b; L3; L4; L5). Qed.
```

**`ADM.v` 447〜450 行**

```coq
Lemma p_l6 : forall e h, state s' e = STOPPED ->
  lastStop s' e = K_invol \/ lastStop s' e = K_exit ->
  share s' e = SH_NONE /\ pmp s' e h = P_NONE.
Proof. destruct Hst; crush ltac:(L1a; L1b; L4; L6). Qed.
```

**`ADM.v` 452〜453 行**

```coq
Lemma p_l7 : forall e, phase s' e = ZEROED -> share s' e <> SH_RW -> mem s' e = Zero.
Proof. destruct Hst; crush ltac:(L1a; L1b; L5; L7). Qed.
```

**`ADM.v` 455〜456 行**

```coq
Lemma p_l8a : forall e, state s' e = FRESH -> lastStop s' e = K_none.
Proof. destruct Hst; crush ltac:(L1a; L1b; L8a). Qed.
```

**`ADM.v` 458〜463 行**

```coq
Lemma p_l8b : forall e,
  state s' e = FRESH \/ state s' e = STOPPED \/
  (state s' e = RUNNING /\ phase s' e <> IDLE) ->
  lastStop s' e = K_none \/ lastStop s' e = K_share_rw ->
  share s' e = SH_RW.
Proof. destruct Hst; crush ltac:(L1a; L1b; L8a; L8b). Qed.
```

**`ADM.v` 465〜467 行**

```coq
Lemma p_l8c : forall e, state s' e = STOPPED \/ state s' e = RUNNING ->
  KeepKind (lastStop s' e) -> share s' e <> SH_RW.
Proof. destruct Hst; crush ltac:(L8a; L8c). Qed.
```

**`ADM.v` 469〜471 行**

```coq
Lemma p_l9 : forall e, share s' e = SH_RW -> state s' e <> INVALID ->
  meta s' e = sentMeta s' e.
Proof. destruct Hst; crush ltac:(L1b; L9). Qed.
```

**`ADM.v` 473〜476 行**

```coq
Lemma p_l10 : forall e,
  state s' e = STOPPED \/ (state s' e = RUNNING /\ phase s' e <> IDLE) ->
  KeepKind (lastStop s' e) -> mem s' e = snap s' e.
Proof. destruct Hst; crush ltac:(L1a; L1b; L5; L8a; L8c; L10). Qed.
```

13 個の補題と、`crush` に渡す条件をまとめる。「理由の例」は、渡した条件が要る場合の1つである。

| 補題 | 行 | 保たれる条件 | 渡す条件（遷移前） | 理由の例 |
|---|---|---|---|---|
| `p_l1a` | 422 | `i_l1a` | L1a、L1b | 実行・再開の要求で `h` が実行 hart になるとき、他の hart が `e` の文脈にいないこと。いれば L1a、L1b から `e` は `RUNNING` で、前提（`FRESH` か `STOPPED`）に反する |
| `p_l1b` | 425 | `i_l1b` | L1a、L1b | 作成や破棄の開始で `state` が変わるとき、`e` に実行 hart がいないこと |
| `p_l2` | 432 | `i_l2` | L1a、L1b、L2 | 進入で権限 `P_RW` を与えるとき、`e` が `FRESH` でないこと（実行 hart がいるので `RUNNING`） |
| `p_l3` | 435 | `i_l3` | L1a、L1b、L2、L3 | 実行の要求は回収を飛ばして検証に進むので、`FRESH` で権限がないこと（L2）が要る。停止で権限を与えるとき、`e` は検証中でないこと（L1a、L1b） |
| `p_l4` | 438 | `i_l4` | L1a、L1b、L3、L4 | 進入のとき、実行 hart 以外に権限がないこと（検証中なので L3） |
| `p_l5` | 442 | `i_l5` | L1a、L1b、L3、L4、L5 | 進入で共有状態が `SH_NONE` になるとき、他の hart に権限がないこと（L3）。共有なしの停止のとき、実行 hart 以外に権限がないこと（L4） |
| `p_l6` | 447 | `i_l6` | L1a、L1b、L4、L6 | 割り込みと exit による停止のとき、実行 hart 以外に権限がないこと（L4） |
| `p_l7` | 452 | `i_l7` | L1a、L1b、L5、L7 | ゼロ化の後に敵対者が書けるのは、権限が `P_RW` のときで、そのとき共有状態は `SH_RW` である（L5）。エンクレーブ自身は、ゼロ化の後は動いていない（L1a、L1b） |
| `p_l8a` | 455 | `i_l8a` | L1a、L1b、L8a | — |
| `p_l8b` | 458 | `i_l8b` | L1a、L1b、L8a、L8b | 進入で共有状態が `SH_NONE` になるとき、`e` は `RUNNING` で段階は `IDLE` になるので、条件の前提から外れる（L1b） |
| `p_l8c` | 465 | `i_l8c` | L8a、L8c | 実行の要求で `FRESH` から `RUNNING` になるとき、停止の記録は `K_none` で、`KeepKind` でないこと（L8a） |
| `p_l9` | 469 | `i_l9` | L1b、L9 | — |
| `p_l10` | 473 | `i_l10` | L1a、L1b、L5、L8a、L8c、L10 | 敵対者が書けるなら共有状態は `SH_RW` である（L5）。直近の停止が書き込みを許さないものなら `SH_RW` でない（L8c）。したがって、その間は敵対者が書けない。エンクレーブ自身が書けるのは段階が `IDLE` のときだけである（L1a、L1b） |

「渡す条件」は、`crush` が使えるようにした条件で、すべてを実際に使うとは限らない。各条件の保存が実際に必要とする最小の組は、`SUMMARY.pdf` 4.3節の表にある。

13 個の補題 × 15 個の規則で、195 個の組を調べることになる。`make prove` の時間（約3分）のほとんどは、ここで使う。

**`ADM.v` 478〜482 行**

```coq
Lemma inv_step : Inv s'.
Proof.
  constructor.
  - exact p_l1a. - exact p_l1b. - exact p_l2. - exact p_l3. - exact p_l4. - exact p_l5. - exact p_l6. - exact p_l7. - exact p_l8a. - exact p_l8b. - exact p_l8c. - exact p_l9. - exact p_l10.
Qed.
```

補題 `inv_step` は `Inv s'` を述べる。`constructor` で 13 個のゴールに分け、それぞれを上の補題で閉じる（`exact`）。`-` は、ゴールを1つずつ区切る記号である。補題の順序は、`Inv` のフィールドの順序と同じである。

**`ADM.v` 484 行**

```coq
End Preservation.
```

セクションを閉じる。これ以降、`inv_step` は「すべての `s`、`s'` について、`Inv s` かつ `step s s'` ならば `Inv s'`」という補題になる（`inv_step s s' HI Hst` の形で使う）。

### 1.15 到達可能なすべての状態で不変条件が成り立つ

**`ADM.v` 486〜492 行**

```coq
(** The invariant holds in every reachable state. *)
Theorem inv_reachable : forall s, reachable s -> Inv s.
Proof.
  induction 1.
  - exact inv_init.
  - eapply inv_step; eassumption.
Qed.
```

定理 `inv_reachable` は、到達可能などの状態も不変条件を満たすことを述べる。

| 行 | タクティク | 内容 |
|---|---|---|
| 489 | `induction 1` | 1つ目の前提 `reachable s` についての帰納法。`reachable` の2つの規則に対応して、ゴールが2つになる |
| 490 | `exact inv_init` | `R_init` の場合。示すのは `Inv init` で、`inv_init` そのものである |
| 491 | `eapply inv_step; eassumption` | `R_step` の場合。帰納法の仮定 `Inv s` と `step s s'` が文脈にあり、示すのは `Inv s'` である。`inv_step` を使い、その前提を文脈から探す |

このファイルで帰納法を使う証明は、これだけである。

### 1.16 状態の性質

**`ADM.v` 494 行**

```coq
(** ** Intermediate properties and E1, for every reachable state *)
```

**`ADM.v` 496 行**

```coq
Section StateProperties.
```

**`ADM.v` 498〜499 行**

```coq
Variable s : St.
Hypothesis R : reachable s.
```

**`ADM.v` 501 行**

```coq
Let Hinv : Inv s := inv_reachable s R.
```

セクション `StateProperties` では、到達可能な状態 `s` を1つ固定する。`Hinv` は `Inv s` の証明で、`inv_reachable` から得る。`Let` で定めるので、このセクションの中だけの名前である。以下の定理は、`Hinv` から条件を取り出して導く。

セクションを閉じると、どの定理も「すべての到達可能な状態 `s` について」という形になる。

#### L1

**`ADM.v` 503〜511 行**

```coq
(** L1: a hart that runs or enters an enclave is its runner, and the
    enclave is running. *)
Theorem L1_RunnerConsistent : forall e h,
  ctx s h = Enc e \/ ctx s h = Sm e ->
  state s e = RUNNING /\ runner s e = Some h.
Proof.
  intros e h H. pose proof (i_l1a s Hinv e h H) as Hr.
  destruct (i_l1b s Hinv e h Hr). auto.
Qed.
```

「hart `h` の文脈が `Enc e` か `Sm e` なら、`e` は `RUNNING` で、実行 hart は `h` である」。`i_l1a` と `i_l1b` をつないで得る。

| 行 | タクティク | 内容 |
|---|---|---|
| 509 | `intros e h H` | `e`、`h` と前提 `H` を仮定に移す |
| 509 | `pose proof (i_l1a s Hinv e h H) as Hr` | `i_l1a` から `Hr : runner s e = Some h` を得る |
| 510 | `destruct (i_l1b s Hinv e h Hr)` | `i_l1b` に `Hr` を渡し、得られる `/\` を2つの仮定に分ける。1つ目が `state s e = RUNNING` である |
| 510 | `auto` | 結論の2つの部分は、どちらも仮定にある |

#### L2、L3

**`ADM.v` 513〜516 行**

```coq
(** L2: right after creation, no hart has a permission. *)
Theorem L2_InitialProtection : forall e h,
  state s e = FRESH -> pmp s e h = P_NONE.
Proof. exact (i_l2 s Hinv). Qed.
```

**`ADM.v` 518〜521 行**

```coq
(** L3: during validation, no hart has a permission. *)
Theorem L3_NoAccessDuringValidation : forall e h,
  phase s e = VALIDATING -> pmp s e h = P_NONE.
Proof. exact (i_l3 s Hinv). Qed.
```

主張は `i_l2`、`i_l3` と同じなので、証明は `exact (i_l2 s Hinv)`（その条件そのもの）である。

#### L4

**`ADM.v` 523〜533 行**

```coq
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
```

「`h` が `e` を実行中なら、`h` の権限は `P_RW` で、`h` と異なるすべての `h2` には権限がない」。`i_l4` は `h2` の `forall` が先頭にあるので、内側に移す。

| 行 | タクティク | 内容 |
|---|---|---|
| 530 | `intros e h H. split.` | 結論の `/\` を2つのゴールに分ける |
| 531 | `exact (proj1 (i_l4 s Hinv e h h H))` | 前半。`i_l4` の `h2` に `h` 自身を入れ、結論の前半（`proj1`）を取る。`h2` は前半に現れないので、何を入れてもよい |
| 532 | `intros h2. exact (proj2 (i_l4 s Hinv e h h2 H))` | 後半。`h2` を仮定に移し、`i_l4` の結論の後半（`proj2`）を取る |

#### L5

**`ADM.v` 535〜545 行**

```coq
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
```

「`e` を実行していない hart `h` について、`e` が存在するなら、`h` の権限は共有状態が許す権限以下である」。`i_l5` の2つの部分から `PermLeq` の形を導く。

| 行 | タクティク | 内容 |
|---|---|---|
| 542 | `destruct (i_l5 …) as [Ha Hb]` | `i_l5` の結論を `Ha`（権限があれば共有状態は `SH_NONE` でない）と `Hb`（権限が `P_RW` なら共有状態は `SH_RW`）に分ける |
| 543 | `destruct (pmp s e h), (share s e)` | 権限 3 通り × 共有状態 3 通り = 9 個のゴールに分ける |
| 543 | `cbn` | `PermLeq` と `HostPerm` を計算する。各ゴールは `True` か `False` になる |
| 543 | `try exact Logic.I` | `True` のゴール（6 個）を閉じる |
| 543 | `exfalso` | 残り（3 個）のゴールは `False` である。仮定が矛盾することを示す |
| 544 | `first [ apply Ha; congruence \| pose proof (Hb eq_refl); congruence ]` | `Ha` から矛盾を導く。だめなら `Hb` から導く |

9 個の場合は次のとおり。

| 権限 | 共有状態 | `PermLeq` | 閉じ方 |
|---|---|---|---|
| `P_NONE` | どれでも（3通り） | `True` | `exact Logic.I` |
| `P_R` | `SH_NONE` | `False` | `Ha`：権限があるのに共有状態が `SH_NONE` |
| `P_R` | `SH_RONLY`、`SH_RW` | `True` | `exact Logic.I` |
| `P_RW` | `SH_NONE` | `False` | `Ha` |
| `P_RW` | `SH_RONLY` | `False` | `Hb`：権限が `P_RW` なのに共有状態が `SH_RW` でない |
| `P_RW` | `SH_RW` | `True` | `exact Logic.I` |

#### L6、L7

**`ADM.v` 547〜552 行**

```coq
(** L6: after an involuntary stop or an exit, the ADM is not shared and no
    hart has a permission. *)
Theorem L6_NoGrantWithoutShare : forall e h,
  state s e = STOPPED -> lastStop s e = K_invol \/ lastStop s e = K_exit ->
  share s e = SH_NONE /\ pmp s e h = P_NONE.
Proof. exact (i_l6 s Hinv). Qed.
```

**`ADM.v` 554〜558 行**

```coq
(** L7: after zeroing, the contents are zero unless the ADM is shared
    writable. *)
Theorem L7_ZeroedBeforeRelease : forall e,
  phase s e = ZEROED -> share s e <> SH_RW -> mem s e = Zero.
Proof. exact (i_l7 s Hinv). Qed.
```

主張は `i_l6`、`i_l7` と同じである。

#### L8

**`ADM.v` 560〜570 行**

```coq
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
```

「`e` が作成直後、停止中、または実行・再開の処理中で、直近の停止が書き込みを許さないものでなければ、共有状態は `SH_RW` である」。`i_l8b` の前提「`K_none` か `K_share_rw`」を、「`KeepKind` でない」に言い換える。

| 行 | タクティク | 内容 |
|---|---|---|
| 568 | `intros e Hst Hk` | `Hst` は状態についての前提、`Hk` は `~ KeepKind (lastStop s e)`。ここの `Hst` は遷移とは関係ない、この証明の中だけの名前である |
| 568 | `apply (i_l8b s Hinv e Hst)` | `i_l8b` を使う。残るゴールは `lastStop s e = K_none \/ lastStop s e = K_share_rw` |
| 569 | `unfold KeepKind in Hk` | `Hk` を「4つのどれでもない」の形に展開する |
| 569 | `destruct (lastStop s e)` | 停止の種類の 6 通りに分ける |
| 569 | `auto` | `K_none` と `K_share_rw` の場合は、ゴールがそのまま成り立つ |
| 569 | `exfalso; apply Hk; auto` | 残りの 4 通りは `KeepKind` に当たるので、`Hk` に反する |

#### L9、L10

**`ADM.v` 572〜576 行**

```coq
(** L9: during a writable share, the metadata the SM holds is the one from
    a legitimate source. *)
Theorem L9_FreshMetadata : forall e,
  share s e = SH_RW -> state s e <> INVALID -> meta s e = sentMeta s e.
Proof. exact (i_l9 s Hinv). Qed.
```

**`ADM.v` 578〜583 行**

```coq
(** L10: unless write access was granted, the contents while stopped and
    while being resumed are those at the stop. *)
Theorem L10_ContentsPreserved : forall e,
  state s e = STOPPED \/ (state s e = RUNNING /\ phase s e <> IDLE) ->
  KeepKind (lastStop s e) -> mem s e = snap s e.
Proof. exact (i_l10 s Hinv). Qed.
```

主張は `i_l9`、`i_l10` と同じである。

#### E1（機密性）

**`ADM.v` 585〜602 行**

```coq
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
```

定理 `E1_Confidentiality` は、到達可能などの状態でも、すべてのエンクレーブ `e` と hart `h` について、次の4つが成り立つことを述べる。

| 行 | 内容 | 元になる定理 |
|---|---|---|
| 589、590 | `e` を実行していない hart の権限は、共有状態が許す権限以下である | L5 |
| 591 | `h` が `e` を実行中なら、`h` と異なる hart には権限がない | L4 の後半 |
| 592、593 | 停止中で、直近の停止が割り込みか exit なら、共有状態は `SH_NONE` で、`h` に権限がない | L6 |
| 594 | ゼロ化済みで、共有状態が `SH_RW` でなければ、内容は `Zero` である | L7 |

証明は、4つを分けて、それぞれを元の定理で閉じる。

| 行 | タクティク | 内容 |
|---|---|---|
| 596 | `intros e h. repeat split.` | `/\` をできるだけ分ける。ゴールは 5 個になる。3つ目の主張は結論が `/\` なので、前提が仮定 `H`、`H0` に移されたうえで2つに分かれる |
| 597 | `exact (L5_OnlyExplicitGrant e h)` | 1つ目 |
| 598 | `intro H. exact (proj2 (L4_ExclusiveWhileRunning e h H))` | 2つ目。L4 の後半を取る |
| 599 | `exact (proj1 (L6_NoGrantWithoutShare e h H H0))` | 3つ目の前半（`share s e = SH_NONE`） |
| 600 | `exact (proj2 (L6_NoGrantWithoutShare e h H H0))` | 3つ目の後半（`pmp s e h = P_NONE`） |
| 601 | `exact (L7_ZeroedBeforeRelease e)` | 4つ目 |

E1 は権限（`pmp`）と共有状態（`share`）について述べる。内容についての補助変数は使わない。

**`ADM.v` 604 行**

```coq
End StateProperties.
```

### 1.17 遷移の性質

**`ADM.v` 606〜609 行**

```coq
(** ** E1 and E2 at the entry into the enclave

    A step from [s] to [s'] enters enclave [e] on hart [h] when
    [ctx s h <> Enc e] and [ctx s' h = Enc e]. *)
```

**`ADM.v` 611 行**

```coq
Section StepProperties.
```

**`ADM.v` 613〜615 行**

```coq
Variables s s' : St.
Hypothesis R : reachable s.
Hypothesis Hst : step s s'.
```

**`ADM.v` 617 行**

```coq
Let Hinv : Inv s := inv_reachable s R.
```

セクション `StepProperties` では、到達可能な状態 `s` と、そこからの遷移 `step s s'` を固定する。`s'` は遷移後の状態である。ここの定理は、「エンクレーブに入る遷移」についてのものである。

「hart `h` がエンクレーブ `e` に入る遷移」は、次の2つの前提で表す。

```text
ctx s h <> Enc e        遷移前、h は e の中にいない
ctx s' h = Enc e        遷移後、h は e の中にいる
```

#### `enter_from_validation`

**`ADM.v` 619〜635 行**

```coq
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
```

補題は、エンクレーブに入る遷移について、遷移前の状態で次の4つが成り立つことを述べる。

| 行 | 結論 | 意味 |
|---|---|---|
| 624 | `phase s e = VALIDATING` | 検証の段階である |
| 624 | `state s e = RUNNING` | `e` は `RUNNING` である |
| 624 | `mem s' e = mem s e` | 遷移は内容を変えない |
| 625 | `share s e <> SH_RW \/ WFo (mem s e) (meta s e)` | 共有状態が `SH_RW` でないか、内容が SM の持つメタデータに対する検証を通る |

つまり、エンクレーブに入る遷移は `S_ValidatePass` だけである。証明は、15 個の規則をすべて調べる。

| 行 | タクティク | 内容 |
|---|---|---|
| 627 | `intros e h Hn He` | `Hn`：遷移前は中にいない。`He`：遷移後は中にいる |
| 627 | `pose proof (i_l1a s Hinv) as A`、`pose proof (i_l1b s Hinv) as B` | L1a、L1b を仮定 `A`、`B` として加える。この後で使うのは `B` である |
| 628 | `destruct Hst` | 遷移を 15 個の規則で場合分けする |
| 628 | `unfold_all; unfold updE, updH in *; cbn in *; cases` | 定義を展開し、`x = e`、`x = h` かどうかで場合分けする。ゴールは 26 個になる |
| 629 | `try congruence; try contradiction` | `He` と `Hn` が矛盾する場合を閉じる。1 個だけ残る |
| 630 | `injection He as ?; subst` | 残ったゴールでは `He : Enc e0 = Enc e` である。ここから `e0 = e` を取り出し、置き換える |
| 631〜633 | `destruct (B e h Hr) as [? _]` | `S_ValidatePass` の前提 `Hr : runner s e = Some h` を L1b に渡し、`state s e = RUNNING` を得る |
| 634 | `repeat split; auto` | 4つの結論を分け、それぞれを仮定から示す |

629 行で閉じる 25 個の場合は、次の2種類である。

- hart `h` の文脈を変えない場合。`He` は `ctx s h = Enc e` になり、`Hn` に反する。
- hart `h` の文脈を `Sm _` か `Host` に変える場合（実行・再開の要求、検証の失敗、停止）。`He` は `Sm _ = Enc e` か `Host = Enc e` になり、成り立たない。

残るのは `S_ValidatePass` で、文脈が変わる hart が `h` である場合である。このとき `S_ValidatePass` の3つの前提と L1b から、4つの結論が得られる。`mem` は `do_validate_pass` で変わらないので、3つ目は `mem s e = mem s e` である。

630〜634 行の `all:` は、残っているすべてのゴールにタクティクを行うことを表す。`match goal with` は、仮定の形で探す。`injection` は、`Enc e0 = Enc e` から `e0 = e` を取り出す（1.3節）。

#### E1（進入時）

**`ADM.v` 637〜645 行**

```coq
(** E1 (at entry): no hart holds a permission when the enclave is entered.
    The step leaves the validation phase, where L3 applies. *)
Theorem E1_RevokedBeforeEnter : forall e h,
  ctx s h <> Enc e -> ctx s' h = Enc e ->
  forall h2, pmp s e h2 = P_NONE.
Proof.
  intros e h Hn He h2. destruct (enter_from_validation e h Hn He) as [Hp _].
  exact (i_l3 s Hinv e h2 Hp).
Qed.
```

定理 `E1_RevokedBeforeEnter` は、エンクレーブ `e` に入る遷移について、遷移前はどの hart `h2` にも権限がないことを述べる。

| 行 | タクティク | 内容 |
|---|---|---|
| 643 | `destruct (enter_from_validation e h Hn He) as [Hp _]` | 上の補題から、1つ目の結論 `Hp : phase s e = VALIDATING` だけを取る |
| 644 | `exact (i_l3 s Hinv e h2 Hp)` | 検証中はどの hart にも権限がない（L3） |

ホストは、権限を持ったままエンクレーブを再開させることができない。

#### E2（完全性）

**`ADM.v` 647〜680 行**

```coq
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
```

定理 `E2_Integrity` は、エンクレーブ `e` に入る遷移について、次を述べる。

| 行 | 結論 | 意味 |
|---|---|---|
| 659 | `mem s' e = mem s e` | 遷移は内容を変えない |
| 660 | `KeepKind (lastStop s e) /\ mem s e = snap s e` | (a) 直近の停止が書き込みを許さないもので、内容は停止時のままである |
| 661 | `WFo (mem s e) (sentMeta s e)` | (b) 内容は、正当な出所から渡されたメタデータに対する検証を通る |

659 行と、「(a) または (b)」が `/\` でつながる。(b) のメタデータは、SM が持つ `meta` ではなく、補助変数の `sentMeta` である。

証明は、直近の停止の種類（6 通り）で場合を分ける。種類は6つのどれかなので、場合は尽きている。

| 行 | タクティク | 内容 |
|---|---|---|
| 663 | `intros e h Hn He` | |
| 664 | `destruct (enter_from_validation …) as [Hp [Hs [Hm Hw]]]` | 補題の4つの結論を得る。`Hp`：検証の段階。`Hs`：`RUNNING`。`Hm`：内容は変わらない。`Hw`：`SH_RW` でないか、`meta` に対する検証を通る |
| 665 | `split; [exact Hm\|]` | 結論を2つに分け、1つ目を `Hm` で閉じる |
| 666、667 | `assert (Hst' : …)` | 「停止中、または `RUNNING` で `IDLE` でない」を示す。`Hs` と `Hp`（`VALIDATING` は `IDLE` でない）から従う。`i_l10` の前提である |
| 668〜670 | `assert (Hst2 : …)` | 「作成直後、停止中、または `RUNNING` で `IDLE` でない」を示す。`Hst'` から従う。`i_l8b` の前提である |
| 671 | `destruct (lastStop s e) eqn:K` | 直近の停止の種類で 6 個のゴールに分ける。`K` は、どの種類かを表す等式である |
| 673〜676 | `1,4: …` | 1 番目（`K_none`）と 4 番目（`K_share_rw`）のゴール。(b) を示す |
| 678、679 | `all: …` | 残りの 4 個（`K_share_none`、`K_share_ro`、`K_invol`、`K_exit`）。(a) を示す |

`K_none`（作成後の最初の実行）と `K_share_rw`（RW 共有の後）の場合（673〜676 行）：

| タクティク | 内容 |
|---|---|
| `right` | `\/` の右、つまり (b) を示す |
| `assert (Hrw : share s e = SH_RW) by (apply (i_l8b s Hinv e Hst2); rewrite K; auto)` | L8b から、共有状態は `SH_RW` である |
| `destruct Hw as [Hw\|Hw]; [contradiction\|]` | `Hw` を2つの場合に分ける。「`SH_RW` でない」は `Hrw` に反するので消える。残るのは `Hw : WFo (mem s e) (meta s e)` |
| `rewrite <- (i_l9 s Hinv e Hrw)` | L9（`meta s e = sentMeta s e`）で、ゴールの `sentMeta s e` を `meta s e` に書き換える。L9 の前提 `state s e <> INVALID` が、もう1つのゴールになる |
| `[exact Hw\|congruence]` | 書き換えたゴールは `Hw` そのもの。もう1つのゴールは `Hs`（`RUNNING`）から従う |

この場合の流れは、「ホストが書けた可能性がある → 共有状態は `SH_RW` のまま（L8b）→ SM は検証を通った内容でしか進入させない（`S_ValidatePass` の前提）→ そのメタデータは正当な出所のもの（L9）」である。

残りの4つの場合（678、679 行）：

| タクティク | 内容 |
|---|---|
| `left` | `\/` の左、つまり (a) を示す |
| `assert (Hk : KeepKind (lastStop s e)) by (rewrite K; unfold KeepKind; auto)` | この種類は `KeepKind` に当たる |
| `split; [rewrite <- K; exact Hk\|exact (i_l10 s Hinv e Hst' Hk)]` | (a) の前半は `Hk`。後半（内容は停止時のまま）は L10 |

E2 は、検証を通った内容が正しいとは述べない。`WF` は任意の述語で、証明はその中身を使わない。述べているのは、「書き込みを許した後は、SM が必ず検証を行い、検証した内容のままエンクレーブに渡す」という仕組みである。

**`ADM.v` 682 行**

```coq
End StepProperties.
```

### 1.18 セクションの終わり

**`ADM.v` 684 行**

```coq
End ADM.
```

セクション `ADM` を閉じる。これ以降、このファイルの定義と定理は、1.2節のパラメータを引数に取る。たとえば `inv_reachable` は次の型になる（`Check inv_reachable.` の出力）。

```text
inv_reachable
     : forall (Hart EID Data Meta : Type)
         (hart_eq_dec : forall x y : Hart, {x = y} + {x <> y})
         (eid_eq_dec : forall x y : EID, {x = y} + {x <> y})
         (Zero : Data) (WF : Data -> Meta -> Prop)
         (s : St Hart EID Data Meta),
       reachable Hart EID Data Meta hart_eq_dec eid_eq_dec Zero WF s ->
       Inv Hart EID Data Meta Zero s
```

「どんな型 `Hart`、`EID`、`Data`、`Meta`、どんな判定の関数、どんな `Zero`、どんな述語 `WF` についても」という形である。E1、E2 も同じ形になる。パラメータは公理ではないので、定理は何の公理にも依存しない（3節）。

各定義が取る引数は、その定義が実際に使うパラメータだけである。たとえば `Inv` は `Hart EID Data Meta Zero` を取り、判定の関数と `WF` は取らない。`ADMRegions.v` では、この引数を明示して使う。

## 2. `ADMRegions.v`

`ADM.v` は、権限を抽象的な表 `pmp s e h` で表した。このファイルは、各エンクレーブの領域（EPM と ADM）がどのアドレスを占めるかをモデルに加え、次を示す。

- 作成のたびに「重ならない」ことを確かめていれば、到達可能などの状態でも保護領域は重ならない（K1）。
- K1 が成り立てば、SM の領域にマッチするエンクレーブ用のエントリはなく（K2）、ADM のアドレスに適用される権限は、エントリの優先順位によらず `pmp s e h` である。

K1 と K2 は、ADM の安全性の証明（E1、E2）では前提である。このファイルはその裏付けで、E1、E2 の証明はこのファイルを使わない。

| 行 | 内容 | 節 |
|---|---|---|
| 1〜30 | ファイル冒頭のコメント | 2.1 |
| 32〜42 | 読み込みとパラメータ | 2.2 |
| 44〜57 | 略記 | 2.3 |
| 59〜86 | 領域 | 2.4 |
| 88〜111 | 遷移関係 `stepR` と到達可能性 `reachableR` | 2.5 |
| 113〜127 | `ADM.v` のモデルとの関係 | 2.6 |
| 129〜160 | `step_cases` | 2.7 |
| 162〜171 | 性質の定義 | 2.8 |
| 173〜193 | `K1_reachable` | 2.9 |
| 195〜212 | `lifecycle_reachable` | 2.10 |
| 214〜231 | PMP のエントリから決まる権限 | 2.11 |
| 233〜277 | K1 から導く補題 | 2.12 |
| 279〜317 | 到達可能な状態についての定理 | 2.13 |
| 1〜319 | セクションの終わり | 2.14 |

### 2.1 ファイル冒頭のコメント

**`ADMRegions.v` 1〜30 行**

```coq
(** * Region placement and the permissions of the PMP entries (K1 and K2)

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

    - K1: the regions of the enclaves overlap neither each other nor the
      SM ([K1_RegionsDisjoint_holds]).
    - K2: no enclave entry matches an address of the SM
      ([K2_SMNotShadowed]).
    - An address of an EPM is matched only by the EPM entry of its enclave
      ([K_EPMIsolated]), and the permission that applies to an address of
      an ADM is [pmp s e h] ([K_ADMPermFaithful]).

    K1 is proved as an invariant; the others follow from K1. *)
```

コメントが述べていることは次のとおり。

- `ADM.v` のモデルに、各エンクレーブの EPM（エンクレーブ専用のメモリ）と ADM の配置を加える。hart がアドレスに対して得る権限は、PMP のエントリから決める。
- エントリの優先度と権限は、コメントの中の表のとおりである。SM の領域が最も高く、権限なし。EPM と ADM が中間。ホスト OS と UTM は最も低く、モデルには入れない。
- アドレスは任意の型で、領域は任意のアドレスの集合である。エントリは、ちょうどその領域のアドレスにマッチする。
- 中間のエントリどうしの優先順位は決めない。定理は「そのアドレスにマッチするすべてのエントリ」について述べる。
- 到達可能なすべての状態について、K1、K2 と、EPM と ADM のアドレスにマッチするエントリについての2つの定理を証明する。K1 は不変条件として示し、他は K1 から導く。

### 2.2 読み込みとパラメータ

**`ADMRegions.v` 32 行**

```coq
From ADMVerif Require Import ADM.
```

`ADM.v` を読み込む。`ADMVerif` は、`Makefile` が `rocq/` のディレクトリに付けている名前である（`-Q rocq ADMVerif`）。

**`ADMRegions.v` 34 行**

```coq
Section Regions.
```

**`ADMRegions.v` 36〜42 行**

```coq
Variables Hart EID Data Meta Addr : Type.
Hypothesis hart_eq_dec : forall x y : Hart, {x = y} + {x <> y}.
Hypothesis eid_eq_dec : forall x y : EID, {x = y} + {x <> y}.
Variable Zero : Data.
Variable WF : Data -> Meta -> Prop.
(** Addresses occupied by the SM. *)
Variable SMRegion : Addr -> Prop.
```

セクション `Regions` を始める。パラメータは `ADM.v` と同じものに、次の2つを加える。

| 名前 | 意味 |
|---|---|
| `Addr` | アドレスの型。任意である |
| `SMRegion` | SM が占めるアドレスの集合。`SMRegion a` は「アドレス `a` は SM の領域にある」と読む |

### 2.3 略記

**`ADMRegions.v` 44〜57 行**

```coq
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
```

`ADM.v` の定義は、セクションを閉じた後はパラメータを引数に取る（1.18節）。毎回書くのは長いので、このファイルのパラメータを渡したものに短い名前を付ける。`Local` なので、このファイルの中だけで有効である。

| 略記 | 元の定義 | 渡すパラメータ |
|---|---|---|
| `St` | 状態の型 | 4つの型 |
| `state`、`phase`、`ctx`、`pmp` | 状態のフィールド | 4つの型 |
| `Host` | 文脈 `Host` | `EID` |
| `init` | 初期状態 | 4つの型と `Zero` |
| `step`、`reachable` | 遷移関係、到達可能性 | すべて |
| `do_create`、`do_destroy_free` | 作成、解放の後の状態 | 4つの型と `eid_eq_dec` |

### 2.4 領域

**`ADMRegions.v` 59 行**

```coq
(** ** Regions *)
```

**`ADMRegions.v` 61〜65 行**

```coq
(** A region is a set of addresses. *)
Definition Region := Addr -> Prop.
Definition Empty (R : Region) : Prop := forall a, ~ R a.
Definition Disjoint (R1 R2 : Region) : Prop := forall a, R1 a -> R2 a -> False.
Definition Union (R1 R2 : Region) : Region := fun a => R1 a \/ R2 a.
```

| 定義 | 意味 |
|---|---|
| `Region` | 領域。アドレスの集合を、述語 `Addr -> Prop` で表す。`R a` は「`a` は `R` に入る」 |
| `Empty R` | `R` は空である（どのアドレスも入らない） |
| `Disjoint R1 R2` | `R1` と `R2` は交わらない（両方に入るアドレスはない） |
| `Union R1 R2` | `R1` と `R2` の和集合 |

**`ADMRegions.v` 67〜70 行**

```coq
Record Rg := mkRg {
  epm : EID -> Region;   (* pages of e's private memory (empty if e does not exist) *)
  adm : EID -> Region    (* pages of e's ADM            (empty if e does not exist) *)
}.
```

`Rg` は領域の配置である。2つのフィールドを持つ。

| フィールド | 意味 |
|---|---|
| `epm r e` | 配置 `r` での、エンクレーブ `e` の EPM の領域。`e` が存在しなければ空 |
| `adm r e` | エンクレーブ `e` の ADM の領域。`e` が存在しなければ空 |

**`ADMRegions.v` 72〜73 行**

```coq
(** The protected region of [e]. *)
Definition Prot (r : Rg) (e : EID) : Region := Union (epm r e) (adm r e).
```

`Prot r e` は、`e` の保護領域の全体（EPM と ADM の和集合）である。

**`ADMRegions.v` 75〜78 行**

```coq
(** [r] with the regions of [e] replaced by [Re] and [Ra]. *)
Definition setR (r : Rg) (e : EID) (Re Ra : Region) : Rg :=
  mkRg (fun x => if eid_eq_dec x e then Re else epm r x)
       (fun x => if eid_eq_dec x e then Ra else adm r x).
```

`setR r e Re Ra` は、配置 `r` のうち、エンクレーブ `e` の EPM を `Re` に、ADM を `Ra` に変えた配置である。`ADM.v` の `updE` と同じ書き方である。

**`ADMRegions.v` 80 行**

```coq
Definition emptyR : Region := fun _ => False.
```

`emptyR` は空の領域である（どのアドレスについても `False`）。

**`ADMRegions.v` 82〜86 行**

```coq
(** Guard of a creation: the new regions overlap neither each other, the
    SM, nor any region of another enclave. *)
Definition NoOverlap (r : Rg) (e : EID) (Re Ra : Region) : Prop :=
  Disjoint Re Ra /\ Disjoint (Union Re Ra) SMRegion /\
  forall e2, e2 <> e -> Disjoint (Union Re Ra) (Prot r e2).
```

`NoOverlap r e Re Ra` は、エンクレーブ `e` に新しく割り当てる領域 `Re`（EPM）と `Ra`（ADM）が、いまの配置 `r` で何とも重ならないことを表す。3つの条件の `/\` である。

| 行 | 条件 | 意味 |
|---|---|---|
| 85 | `Disjoint Re Ra` | 新しい EPM と ADM は交わらない |
| 85 | `Disjoint (Union Re Ra) SMRegion` | 新しい領域は SM の領域と交わらない |
| 86 | `forall e2, e2 <> e -> Disjoint (Union Re Ra) (Prot r e2)` | 新しい領域は、他のどのエンクレーブの保護領域とも交わらない |

これは作成の前提として使う（2.5節）。K1 が Keystone に求めることを、作成の操作についての条件として書いたものである。

### 2.5 遷移関係と到達可能性

**`ADMRegions.v` 88〜93 行**

```coq
(** ** Transitions

    A creation picks the regions, the release at the end of a destruction
    returns both, and every other step leaves them unchanged.  [step_cases]
    below shows that the third constructor covers exactly the remaining
    steps of [ADM.step]. *)
```

コメントは、領域つきのモデルの遷移を説明する。作成が領域を選び、解放が両方の領域を返し、他の遷移は領域を変えない。3つ目の規則が `ADM.v` の残りのすべての遷移を覆うことは、`step_cases`（2.7節）で示す。

**`ADMRegions.v` 95〜106 行**

```coq
Inductive stepR : St * Rg -> St * Rg -> Prop :=
| SR_Create s r h e d m0 Re Ra :
    ctx s h = Host -> state s e = INVALID ->
    NoOverlap r e Re Ra -> ~ Empty Re -> ~ Empty Ra ->
    stepR (s, r) (do_create s e d m0, setR r e Re Ra)
| SR_DestroyFree s r e :
    state s e = DESTROYING -> phase s e = ZEROED ->
    stepR (s, r) (do_destroy_free s e, setR r e emptyR emptyR)
| SR_Other s s' r :
    step s s' ->
    (forall e, state s e = INVALID <-> state s' e = INVALID) ->
    stepR (s, r) (s', r).
```

`stepR` は、状態と配置の組 `(s, r)` についての遷移関係である。規則は3つある。

| 規則 | 行 | 前提 | 遷移後 |
|---|---|---|---|
| `SR_Create` | 96〜99 | `S_Create` の前提（`ctx s h = Host`、`state s e = INVALID`）、`NoOverlap r e Re Ra`、`~ Empty Re`、`~ Empty Ra`（どちらの領域も空でない） | 状態は `do_create s e d m0`、配置は `setR r e Re Ra` |
| `SR_DestroyFree` | 100〜102 | `S_DestroyFree` の前提（`state s e = DESTROYING`、`phase s e = ZEROED`） | 状態は `do_destroy_free s e`、配置は `setR r e emptyR emptyR`（`e` の領域を空にする） |
| `SR_Other` | 103〜106 | `step s s'`（`ADM.v` の遷移）、`forall e, state s e = INVALID <-> state s' e = INVALID`（存在するエンクレーブの集合が変わらない） | 状態は `s'`、配置は `r` のまま |

`SR_Other` の2つ目の前提によって、作成と解放は `SR_Other` には当たらない。作成は `INVALID` を `FRESH` に、解放は `DESTROYING` を `INVALID` に変えるからである。したがって、領域を変えずに作成や解放をすることはできない。

**`ADMRegions.v` 108〜111 行**

```coq
(** The pairs reachable from [init] with every region empty. *)
Inductive reachableR : St * Rg -> Prop :=
| RR_init : reachableR (init, mkRg (fun _ => emptyR) (fun _ => emptyR))
| RR_step p p' : reachableR p -> stepR p p' -> reachableR p'.
```

`reachableR` は、領域つきのモデルでの到達可能性である。`ADM.v` の `reachable` と同じ形で、初期の組は「`init` と、すべての領域が空の配置」である。

### 2.6 `ADM.v` のモデルとの関係

**`ADMRegions.v` 113〜120 行**

```coq
(** Without the regions, a step and a reachable pair are those of [ADM]. *)
Lemma stepR_step : forall p p', stepR p p' -> step (fst p) (fst p').
Proof.
  intros p p' H. destruct H; cbn.
  - eapply S_Create; eassumption.
  - eapply S_DestroyFree; eassumption.
  - assumption.
Qed.
```

補題 `stepR_step` は、領域つきの遷移から配置を忘れると、`ADM.v` の遷移になることを述べる。`fst p` は組 `p` の第1成分（状態）である。

| 行 | タクティク | 内容 |
|---|---|---|
| 116 | `intros p p' H. destruct H; cbn.` | `stepR` の3つの規則で場合分けする。`cbn` で `fst (s, r)` を `s` にする |
| 117 | `eapply S_Create; eassumption` | 作成。`ADM.v` の規則 `S_Create` を使い、その前提を仮定から探す |
| 118 | `eapply S_DestroyFree; eassumption` | 解放。同じ |
| 119 | `assumption` | その他。`step s s'` が前提にある |

**`ADMRegions.v` 122〜127 行**

```coq
Lemma reachableR_reachable : forall p, reachableR p -> reachable (fst p).
Proof.
  induction 1.
  - apply R_init.
  - eapply R_step; [eassumption | apply stepR_step; assumption].
Qed.
```

補題 `reachableR_reachable` は、領域つきのモデルで到達可能な組の状態は、`ADM.v` のモデルでも到達可能であることを述べる。`reachableR` についての帰納法（`induction 1`）で示す。初期の組は `R_init`、遷移は `R_step` と `stepR_step` による。`[a | b]` は、2つのゴールにそれぞれ `a`、`b` を行うことを表す。

この補題によって、`ADM.v` のすべての定理が、領域つきのモデルの状態についても使える。

### 2.7 `step_cases`

**`ADMRegions.v` 129〜160 行**

```coq
(** Every step from a reachable state is a creation, a release, or a step
    that keeps the set of existing enclaves; so [stepR] has a counterpart
    for every step of [ADM.step].

    A transition that changes [state] has a guard on [state], except
    [S_ValidateFail]; there the enclave has a runner, so it is running. *)
Lemma step_cases : forall s s', reachable s -> step s s' ->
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
  (* S_ValidateFail: the enclave has a runner, so it is RUNNING (i_l1b) *)
  match goal with
  | Hr : _ = Some _ |- _ =>
      pose proof (proj1 (i_l1b _ _ _ _ _ _
                           (inv_reachable Hart EID Data Meta hart_eq_dec
                              eid_eq_dec Zero WF s R) _ _ Hr))
  end.
  split; intro; congruence.
Qed.
```

補題 `step_cases` は、到達可能な状態からの `ADM.v` の遷移が、次の3つのどれかであることを述べる。

| 行 | 場合 |
|---|---|
| 136、137 | 作成である（`s' = do_create s e d m0` で、作成の前提が成り立つ） |
| 138、139 | 解放である（`s' = do_destroy_free s e` で、解放の前提が成り立つ） |
| 140 | 存在するエンクレーブの集合を変えない |

3つは、`stepR` の3つの規則の前提に当たる。したがって、`ADM.v` のどの遷移にも、対応する `stepR` の遷移がある（配置が `NoOverlap` を満たせる限り）。領域つきのモデルは、`ADM.v` の遷移を取りこぼしていない。

| 行 | タクティク | 内容 |
|---|---|---|
| 142 | `intros s s' R H` | `R`：`s` は到達可能。`H`：`step s s'` |
| 143 | `destruct H as [h e d m0 \| \| … \| e \| \|]` | 15 個の規則で場合分けする。`\|` で区切った 15 個の欄が、規則の順に対応する。1 番目（作成）と 13 番目（解放）では変数に名前を付け、他は Rocq に任せる |
| 144、145 | `[left; exists h, e, d, m0; auto \| .. \| right; left; exists e; auto \| \| ]` | 1 番目のゴール（作成）は1つ目の場合、13 番目（解放）は2つ目の場合として閉じる。`..` は「間のゴールには何もしない」を表す |
| 146 | `right; right; intro x` | 残りの 13 個のゴールは、3つ目の場合として示す。`x` は任意のエンクレーブ |
| 147〜149 | `unfold …; cbn` | 遷移後の状態の定義を展開し、`state` を取り出す |
| 150 | `try destruct (eid_eq_dec x e); subst; try tauto` | `x = e` かどうかで分ける。`state` が変わらない場合は `tauto` で閉じる |
| 151 | `try (split; intro; intuition congruence)` | `state` が変わる場合。遷移前の `state` が前提から分かるので、`INVALID` かどうかは変わらない |
| 153〜158 | `match goal with … end` | 1 個だけ残るゴール（検証の失敗）で、L1b を使う |
| 159 | `split; intro; congruence` | 閉じる |

151 行までで閉じないのは、検証の失敗（`S_ValidateFail`）で `x = e` の場合である。残るゴールは次のとおり。

```text
  R : reachable s
  H0 : runner s e = Some h
  ============================
  state s e = INVALID <-> DESTROYING = INVALID
```

右辺は成り立たないので、`state s e = INVALID` でないことを示す必要がある。ところが `S_ValidateFail` の前提には `state` についてのものがない。そこで、153〜158 行は `ADM.v` の不変条件を使う。`inv_reachable … s R` は `Inv s` の証明で、その `i_l1b` に `H0` を渡すと「`state s e = RUNNING` かつ …」が得られる。`proj1` で前半を取り出す。`i_l1b` の後の `_` は、Rocq に推論させる引数である。

これで `state s e = RUNNING` が仮定に加わり、両辺とも成り立たないので同値である（159 行）。補題の前提に「`s` は到達可能」があるのは、このためである。

### 2.8 性質の定義

**`ADMRegions.v` 162 行**

```coq
(** ** Properties *)
```

**`ADMRegions.v` 164〜167 行**

```coq
(** K1: protected regions are pairwise disjoint. *)
Definition K1_RegionsDisjoint (r : Rg) : Prop :=
  (forall e, Disjoint (epm r e) (adm r e) /\ Disjoint (Prot r e) SMRegion) /\
  (forall e1 e2, e1 <> e2 -> Disjoint (Prot r e1) (Prot r e2)).
```

`K1_RegionsDisjoint r` は、配置 `r` で保護領域が重ならないことを表す。2つの部分の `/\` である。

| 行 | 内容 |
|---|---|
| 166 | すべての `e` について、`e` の EPM と ADM は交わらず、`e` の保護領域は SM の領域と交わらない |
| 167 | 異なる `e1`、`e2` について、保護領域は交わらない |

**`ADMRegions.v` 169〜171 行**

```coq
(** Regions exist exactly while the enclave exists. *)
Definition K_RegionsFollowLifecycle (s : St) (r : Rg) : Prop :=
  forall e, state s e = INVALID <-> (Empty (epm r e) /\ Empty (adm r e)).
```

`K_RegionsFollowLifecycle s r` は、「`e` が存在しない（`INVALID`）」ことと「`e` の EPM も ADM も空である」ことが同値であることを表す。領域があるのは、エンクレーブが存在する間だけである。

### 2.9 `K1_reachable`

**`ADMRegions.v` 173〜193 行**

```coq
(** K1 is an invariant.  [NoOverlap] gives it for the regions of a new
    enclave, a release empties two regions, and the other steps change
    none. *)
Lemma K1_reachable : forall p, reachableR p -> K1_RegionsDisjoint (snd p).
Proof.
  unfold K1_RegionsDisjoint, Disjoint, Prot, Union.
  induction 1 as [|p p' _ [IH1 IH2] H].
  - cbn. unfold emptyR. firstorder.
  - destruct H as [s r h e d m0 Re Ra _ _ [N1 [N2 N3]] _ _ | s r e _ _ | ];
      cbn in *; unfold Disjoint, Union, emptyR in *; [split | split | auto].
    + intro x. destruct (eid_eq_dec x e); [subst; split; auto | apply IH1].
    + intros e1 e2 Hne a.
      destruct (eid_eq_dec e1 e), (eid_eq_dec e2 e); subst;
        [congruence | | | apply (IH2 e1 e2 Hne a)].
      * exact (N3 e2 (fun E => Hne (eq_sym E)) a).
      * intros H1 H2. exact (N3 e1 Hne a H2 H1).
    + intro x. destruct (eid_eq_dec x e); [tauto | apply IH1].
    + intros e1 e2 Hne a.
      destruct (eid_eq_dec e1 e), (eid_eq_dec e2 e); try tauto.
      apply (IH2 e1 e2 Hne a).
Qed.
```

補題 `K1_reachable` は、到達可能などの組でも K1 が成り立つことを述べる。`snd p` は組 `p` の第2成分（配置）である。`reachableR` についての帰納法で示す。

| 行 | タクティク | 内容 |
|---|---|---|
| 178 | `unfold K1_RegionsDisjoint, Disjoint, Prot, Union` | 定義を展開する。`Disjoint` は「両方に入るアドレスがあれば `False`」の形になる |
| 179 | `induction 1 as [\|p p' _ [IH1 IH2] H]` | 帰納法。遷移の場合の名前を付ける。`_` は使わない仮定を捨てる。帰納法の仮定（遷移前の K1）は、2つの部分 `IH1`（166 行の部分）と `IH2`（167 行の部分）に分ける。`H` は `stepR p p'` |
| 180 | `cbn. unfold emptyR. firstorder.` | 初期の組。すべての領域が空なので、「入るアドレス」は `False` である。`firstorder` は一階述語論理の自動証明 |
| 181 | `destruct H as [… \| … \| ]` | 遷移を3つの規則で場合分けする。作成では、`NoOverlap` の3条件を `N1`、`N2`、`N3` と名付ける。使わない前提は `_` で捨てる |
| 182 | `cbn in *; unfold Disjoint, Union, emptyR in *; [split \| split \| auto]` | 作成と解放は、K1 の2つの部分に分ける（ゴールは2個ずつ）。その他の遷移は配置が変わらないので、帰納法の仮定そのまま（`auto`） |

ここで4個のゴールが残る。`+` で区切った4つが、それぞれを閉じる。

| 行 | ゴール | 内容 |
|---|---|---|
| 183 | 作成、166 行の部分 | エンクレーブ `x` について示す。`x = e`（新しいエンクレーブ）なら、`N1`（EPM と ADM が交わらない）と `N2`（SM と交わらない）。`x <> e` なら領域は変わらないので `IH1` |
| 184〜188 | 作成、167 行の部分 | 異なる `e1`、`e2` について示す。それぞれが `e` と等しいかどうかで4通りに分ける（下の表） |
| 189 | 解放、166 行の部分 | `x = e` なら領域は空なので明らか（`tauto`）。`x <> e` なら `IH1` |
| 190〜192 | 解放、167 行の部分 | `e1` か `e2` が `e` なら、その領域は空なので明らか（`try tauto`）。どちらも `e` でなければ `IH2` |

184〜188 行の4通り：

| `e1` | `e2` | 行 | 閉じ方 |
|---|---|---|---|
| `= e` | `= e` | 186 | `e1 <> e2` に反する（`congruence`） |
| `= e` | `<> e` | 187 | 新しい領域と `e2` の領域。`N3` を `e2` に使う。`N3` が求める `e2 <> e` は、`Hne : e <> e2` の左右を入れ替えて作る（`fun E => Hne (eq_sym E)`） |
| `<> e` | `= e` | 188 | `e1` の領域と新しい領域。`N3` を `e1` に使う。2つの前提の順序が逆なので、`H1`、`H2` を入れ替えて渡す |
| `<> e` | `<> e` | 186 | どちらも変わらないので `IH2` |

`*` は、`+` の中でさらにゴールを区切る記号である。

要点は、作成の前提 `NoOverlap` が、新しい領域についての K1 をちょうど与えることである。他のエンクレーブの領域は変わらないので、帰納法の仮定で足りる。

### 2.10 `lifecycle_reachable`

**`ADMRegions.v` 195〜212 行**

```coq
(** So is [K_RegionsFollowLifecycle]: a creation picks non-empty regions,
    a release empties them, and the other steps keep the set of existing
    enclaves. *)
Lemma lifecycle_reachable : forall p, reachableR p ->
  K_RegionsFollowLifecycle (fst p) (snd p).
Proof.
  unfold K_RegionsFollowLifecycle, Empty.
  induction 1 as [|p p' _ IH H].
  - cbn. unfold emptyR. tauto.
  - destruct H as [s r h e d m0 Re Ra _ _ _ NRe NRa | s r e _ _ | s s' r _ Hi];
      cbn in *; intro x.
    + unfold updE; cbn. destruct (eid_eq_dec x e); [subst | apply IH].
      split; [discriminate | intros [E _]; contradiction].
    + unfold updE; cbn. destruct (eid_eq_dec x e); [subst | apply IH].
      unfold emptyR. tauto.
    + destruct (Hi x) as [Hi1 Hi2]. destruct (IH x) as [IH1 IH2].
      split; intro Hx; [apply IH1, Hi2, Hx | apply Hi1, IH2, Hx].
Qed.
```

補題 `lifecycle_reachable` は、到達可能などの組でも「存在しないことと、領域が空であることは同値」が成り立つことを述べる。

| 行 | タクティク | 内容 |
|---|---|---|
| 201 | `unfold K_RegionsFollowLifecycle, Empty` | 定義を展開する |
| 202 | `induction 1 as [\|p p' _ IH H]` | 帰納法 |
| 203 | `cbn. unfold emptyR. tauto.` | 初期の組。すべて `INVALID` で、すべての領域が空 |
| 204、205 | `destruct H as […]; cbn in *; intro x` | 3つの規則で場合分けする。作成では、「空でない」の前提を `NRe`、`NRa` と名付ける。`x` は任意のエンクレーブ |
| 206、207 | 作成 | `x <> e` なら変わらないので `IH`。`x = e` なら、左辺は `FRESH = INVALID` で成り立たず（`discriminate`）、右辺「`Re` も `Ra` も空」は `NRe` に反する（`contradiction`）。両辺とも成り立たないので同値 |
| 208、209 | 解放 | `x <> e` なら `IH`。`x = e` なら、左辺は `INVALID = INVALID`、右辺は「空の領域は空」で、両辺とも成り立つ（`tauto`） |
| 210、211 | その他 | 配置は変わらない。`SR_Other` の前提 `Hi`（`INVALID` かどうかは遷移の前後で同じ）と `IH` の同値をつなぐ |

作成の前提に「領域は空でない」があるのは、この性質のためである。

### 2.11 PMP のエントリから決まる権限

**`ADMRegions.v` 214 行**

```coq
(** ** Permissions derived from the PMP entries *)
```

**`ADMRegions.v` 216〜217 行**

```coq
(** Permission of an entry: everything, or a permission of [ADM.Perm]. *)
Inductive MPerm := MP_ALL | MP (p : Perm).
```

`MPerm` は、エントリが与える権限である。`MP_ALL` は「すべて許す」、`MP p` は `ADM.v` の権限 `p`（`P_NONE`、`P_R`、`P_RW`）である。`MP_ALL` は EPM のためにある（EPM では実行も許すので、`Perm` の値では表せない）。

**`ADMRegions.v` 219〜224 行**

```coq
(** Permission of the EPM entry of [e] on hart [h]. *)
Definition EpmPerm (s : St) (h : Hart) (e : EID) : MPerm :=
  match ctx s h with
  | ADM.Enc _ e' => if eid_eq_dec e' e then MP_ALL else MP P_NONE
  | _ => MP P_NONE
  end.
```

`EpmPerm s h e` は、hart `h` での、エンクレーブ `e` の EPM のエントリの権限である。`h` が `e` を実行中なら `MP_ALL`、そうでなければ `MP P_NONE` である。

| 行 | `ctx s h` | 値 |
|---|---|---|
| 222 | `Enc e'` で `e' = e` | `MP_ALL` |
| 222 | `Enc e'` で `e' <> e` | `MP P_NONE` |
| 223 | それ以外（`Host`、`Sm _`） | `MP P_NONE` |

**`ADMRegions.v` 226〜231 行**

```coq
(** [MatchPerms s r h a p]: [p] is the permission of some middle-priority
    entry of hart [h] that matches address [a]. *)
Definition MatchPerms (s : St) (r : Rg) (h : Hart) (a : Addr) (p : MPerm)
  : Prop :=
  (exists e, epm r e a /\ p = EpmPerm s h e) \/
  (exists e, adm r e a /\ p = MP (pmp s e h)).
```

`MatchPerms s r h a p` は、「hart `h` で、アドレス `a` にマッチする中間の優先度のエントリのうち、権限が `p` であるものがある」ことを表す。2つの場合の `\/` である。

| 行 | 場合 |
|---|---|
| 230 | あるエンクレーブ `e` の EPM に `a` が入り、`p` はその EPM のエントリの権限である |
| 231 | あるエンクレーブ `e` の ADM に `a` が入り、`p` は `pmp s e h` である |

「エントリがマッチするのは、ちょうどその領域のアドレスである」ことを、ここでは定義として置いている（K3 に当たる）。`a` にマッチするエントリが複数あれば、`MatchPerms` を満たす `p` も複数ありうる。どれが実際に適用されるかは優先順位で決まるが、以下の補題は「満たす `p` は1つしかない」ことを示すので、優先順位によらない。

### 2.12 K1 から導く補題

**`ADMRegions.v` 233〜235 行**

```coq
(** Consequences of K1, for any state and any placement that satisfies
    it. *)
Section Derived.
```

**`ADMRegions.v` 237〜238 行**

```coq
Variables (s : St) (r : Rg).
Hypothesis K1 : K1_RegionsDisjoint r.
```

セクション `Derived` では、状態 `s` と配置 `r` を固定し、`r` が K1 を満たすと仮定する。到達可能であることは仮定しない。ここの補題は、K1 を満たすどんな配置についても成り立つ。

**`ADMRegions.v` 240〜246 行**

```coq
(** K2: the SM region is matched by no enclave entry, so the
    highest-priority entry alone decides, and it grants nothing. *)
Lemma SMNotShadowed : forall a h p, SMRegion a -> ~ MatchPerms s r h a p.
Proof.
  intros a h p Ha [[e [He _]] | [e [He _]]];
    apply (proj2 (proj1 K1 e) a); unfold Prot, Union; auto.
Qed.
```

補題 `SMNotShadowed`（K2）は、SM の領域のアドレス `a` には、エンクレーブ用のどのエントリもマッチしないことを述べる。したがって、SM の領域では最も優先度の高い SM のエントリだけが効き、それは何も許さない。

| 行 | タクティク | 内容 |
|---|---|---|
| 244 | `intros a h p Ha [[e [He _]] \| [e [He _]]]` | `Ha`：`a` は SM の領域にある。`MatchPerms` の2つの場合を分け、それぞれ「`a` は `e` の EPM に入る」「`a` は `e` の ADM に入る」を `He` とする |
| 245 | `apply (proj2 (proj1 K1 e) a)` | K1 の「`e` の保護領域は SM の領域と交わらない」を `a` に使う。示すのは「`a` は `e` の保護領域に入る」と「`a` は SM の領域に入る」 |
| 245 | `unfold Prot, Union; auto` | 前者は `He`、後者は `Ha` |

`proj1 K1` は K1 の前半（166 行）、`proj1 K1 e` はそれをエンクレーブ `e` に当てはめたもの、その `proj2` が SM についての部分である。

**`ADMRegions.v` 248〜260 行**

```coq
(** Whatever the priority order of the middle entries, an address of the
    EPM of [e] is matched only by the EPM entry of [e]. *)
Lemma EPMIsolated : forall e h a p,
  epm r e a -> (MatchPerms s r h a p <-> p = EpmPerm s h e).
Proof.
  intros e h a p Ha. split.
  - intros [[e' [He' P]] | [e' [He' _]]];
      destruct (eid_eq_dec e' e); subst; auto; exfalso.
    + apply (proj2 K1 e' e n a); unfold Prot, Union; auto.
    + apply (proj1 (proj1 K1 e) a); auto.
    + apply (proj2 K1 e' e n a); unfold Prot, Union; auto.
  - intro P. left. eauto.
Qed.
```

補題 `EPMIsolated` は、エンクレーブ `e` の EPM のアドレス `a` について、`MatchPerms` を満たす権限が `EpmPerm s h e` ただ1つであることを述べる。ADM の共有によって、他のエンクレーブの EPM が見えることはない。

| 行 | タクティク | 内容 |
|---|---|---|
| 253 | `intros e h a p Ha. split.` | `Ha`：`a` は `e` の EPM に入る。同値を2つの向きに分ける |
| 254、255 | `intros […]; destruct (eid_eq_dec e' e); subst; auto; exfalso` | 左から右。`a` にマッチするエントリが、エンクレーブ `e'` の EPM か ADM かで分け、さらに `e' = e` かどうかで分ける。「`e` 自身の EPM」の場合は結論そのもの（`auto`）。残りの3つは、起こりえないことを示す |
| 256 | `apply (proj2 K1 e' e n a)` | `e'` の EPM（`e' <> e`）。異なるエンクレーブの保護領域は交わらない |
| 257 | `apply (proj1 (proj1 K1 e) a)` | `e` 自身の ADM。同じエンクレーブの EPM と ADM は交わらない |
| 258 | `apply (proj2 K1 e' e n a)` | `e'` の ADM（`e' <> e`）。異なるエンクレーブの保護領域は交わらない |
| 259 | `intro P. left. eauto.` | 右から左。`e` の EPM のエントリがマッチする |

**`ADMRegions.v` 262〜275 行**

```coq
(** Whatever the priority order, the permission that applies to an address
    of the ADM of [e] is exactly [pmp s e h].  So the theorems of [ADM]
    about [pmp] are about the addresses of the ADM. *)
Lemma ADMPermFaithful : forall e h a p,
  adm r e a -> (MatchPerms s r h a p <-> p = MP (pmp s e h)).
Proof.
  intros e h a p Ha. split.
  - intros [[e' [He' _]] | [e' [He' P]]];
      destruct (eid_eq_dec e' e); subst; auto; exfalso.
    + apply (proj1 (proj1 K1 e) a); auto.
    + apply (proj2 K1 e' e n a); unfold Prot, Union; auto.
    + apply (proj2 K1 e' e n a); unfold Prot, Union; auto.
  - intro P. right. eauto.
Qed.
```

補題 `ADMPermFaithful` は、エンクレーブ `e` の ADM のアドレス `a` について、`MatchPerms` を満たす権限が `pmp s e h` ただ1つであることを述べる。証明は `EPMIsolated` と同じ形である。

| 行 | 場合 | 閉じ方 |
|---|---|---|
| 271 | `e` 自身の EPM | 同じエンクレーブの EPM と ADM は交わらない |
| 272 | `e'` の EPM（`e' <> e`） | 異なるエンクレーブの保護領域は交わらない |
| 273 | `e'` の ADM（`e' <> e`） | 同じ |
| （270 の `auto`） | `e` 自身の ADM | 結論そのもの |
| 274 | 右から左 | `e` の ADM のエントリがマッチする |

この補題によって、`ADM.v` で `pmp s e h` について示した性質が、ADM の各アドレスに実際に適用される権限についての性質になる。

**`ADMRegions.v` 277 行**

```coq
End Derived.
```

セクション `Derived` を閉じる。3つの補題は、「すべての `s`、`r` について、`K1_RegionsDisjoint r` ならば」という形になる。

### 2.13 到達可能な状態についての定理

**`ADMRegions.v` 279〜281 行**

```coq
(** ** Theorems for every reachable state

    The invariants and the lemmas above, for a reachable pair [(s, r)]. *)
```

ここからの定理は、上の補題を「到達可能なすべての組 `(s, r)` について」の形にしたものである。

**`ADMRegions.v` 283〜285 行**

```coq
Theorem K1_RegionsDisjoint_holds : forall s r,
  reachableR (s, r) -> K1_RegionsDisjoint r.
Proof. intros s r H. exact (K1_reachable _ H). Qed.
```

定理 `K1_RegionsDisjoint_holds`（K1）。`K1_reachable` を組 `(s, r)` に使う。`snd (s, r)` は `r` に計算されるので、そのまま合う。

**`ADMRegions.v` 287〜289 行**

```coq
Theorem K_RegionsFollowLifecycle_holds : forall s r,
  reachableR (s, r) -> K_RegionsFollowLifecycle s r.
Proof. intros s r H. exact (lifecycle_reachable _ H). Qed.
```

定理 `K_RegionsFollowLifecycle_holds`。`lifecycle_reachable` を使う。

**`ADMRegions.v` 291〜295 行**

```coq
Theorem K2_SMNotShadowed : forall s r a h p,
  reachableR (s, r) -> SMRegion a -> ~ MatchPerms s r h a p.
Proof.
  intros s r a h p H. apply SMNotShadowed. exact (K1_reachable _ H).
Qed.
```

定理 `K2_SMNotShadowed`（K2）。補題 `SMNotShadowed` を使う（`apply`）。その前提である K1 を、`K1_reachable` で示す。

**`ADMRegions.v` 297〜301 行**

```coq
Theorem K_EPMIsolated : forall s r e h a p,
  reachableR (s, r) -> epm r e a -> (MatchPerms s r h a p <-> p = EpmPerm s h e).
Proof.
  intros s r e h a p H. apply EPMIsolated. exact (K1_reachable _ H).
Qed.
```

定理 `K_EPMIsolated`。補題 `EPMIsolated` と `K1_reachable` による。

**`ADMRegions.v` 303〜308 行**

```coq
Theorem K_ADMPermFaithful : forall s r e h a p,
  reachableR (s, r) -> adm r e a ->
  (MatchPerms s r h a p <-> p = MP (pmp s e h)).
Proof.
  intros s r e h a p H. apply ADMPermFaithful. exact (K1_reachable _ H).
Qed.
```

定理 `K_ADMPermFaithful`。補題 `ADMPermFaithful` と `K1_reachable` による。

**`ADMRegions.v` 310〜317 行**

```coq
(** The invariant of [ADM] holds in the extended model. *)
Theorem reachableR_inv : forall s r,
  reachableR (s, r) -> Inv Hart EID Data Meta Zero s.
Proof.
  intros s r H. apply (inv_reachable Hart EID Data Meta hart_eq_dec eid_eq_dec
                         Zero WF s).
  exact (reachableR_reachable _ H).
Qed.
```

定理 `reachableR_inv` は、領域つきのモデルで到達可能な組の状態が、`ADM.v` の不変条件 `Inv` を満たすことを述べる。`reachableR_reachable`（2.6節）で `ADM.v` の到達可能性に移し、`inv_reachable` を使う。`ADM.v` の定義にパラメータを明示して渡している（1.18節）。

まとめると、到達可能なすべての組について次が成り立つ。

| 定理 | 内容 |
|---|---|
| `reachableR_inv` | `ADM.v` の不変条件（したがって L1〜L10、E1） |
| `K1_RegionsDisjoint_holds` | 保護領域は、互いにも SM とも重ならない（K1） |
| `K_RegionsFollowLifecycle_holds` | 領域があるのは、エンクレーブが存在する間だけ |
| `K2_SMNotShadowed` | SM の領域には、エンクレーブ用のエントリがマッチしない（K2） |
| `K_EPMIsolated` | EPM のアドレスにマッチするのは、そのエンクレーブの EPM のエントリだけ |
| `K_ADMPermFaithful` | ADM のアドレスに適用される権限は `pmp s e h` |

### 2.14 セクションの終わり

**`ADMRegions.v` 319 行**

```coq
End Regions.
```

## 3. `Assumptions.v`

**`Assumptions.v` 1〜2 行**

```coq
(** No theorem of [ADM] and [ADMRegions] depends on an axiom: each command
    below must report "Closed under the global context". *)
```

コメントは、`ADM.v` と `ADMRegions.v` のどの定理も公理に依存しないこと、つまり下の各コマンドが `Closed under the global context` と表示するはずであることを述べる。

**`Assumptions.v` 4 行**

```coq
From ADMVerif Require Import ADM ADMRegions.
```

`ADM.v` と `ADMRegions.v` を読み込む。

**`Assumptions.v` 6〜19 行**

```coq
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
```

**`Assumptions.v` 21〜27 行**

```coq
Print Assumptions step_cases.
Print Assumptions reachableR_inv.
Print Assumptions K1_RegionsDisjoint_holds.
Print Assumptions K_RegionsFollowLifecycle_holds.
Print Assumptions K2_SMNotShadowed.
Print Assumptions K_EPMIsolated.
Print Assumptions K_ADMPermFaithful.
```

`Print Assumptions 定理名.` は、その定理の証明が依存している公理（証明なしで置いた仮定）をすべて表示する。直接使う補題だけでなく、その補題が使う補題もたどる。1つもなければ、次のように表示する。

```text
Closed under the global context
```

調べる定理は 21 個である。

| 行 | ファイル | 定理 |
|---|---|---|
| 6 | `ADM.v` | `inv_reachable` |
| 7〜16 | `ADM.v` | L1〜L10 |
| 17〜19 | `ADM.v` | `E1_Confidentiality`、`E1_RevokedBeforeEnter`、`E2_Integrity` |
| 21、22 | `ADMRegions.v` | `step_cases`、`reachableR_inv` |
| 23〜27 | `ADMRegions.v` | K1、K2 と、K1 から導く3つの定理 |

`make prove` は、このファイルの出力を `rocq/.assumptions.log` に保存し、`Closed under the global context` の行数が `Print Assumptions` の行数（21）と等しいことを確かめる。1つでも公理に依存する定理があれば、`make prove` は失敗する。

`inv_init`、`inv_step`、`enter_from_validation` などの補題は、ここには並んでいないが、並んでいる定理の証明が使うので、一緒に調べられる。

公理がないことの意味は次のとおり。

- 1.2節と 2.2節のパラメータ（型、判定の関数、`Zero`、`WF`、`SMRegion`）は、公理ではなく定理の引数である。定理は、それらが何であっても成り立つ。
- 排中律などの論理の公理も使っていない。
- 証明の途中で `Admitted`（証明を省略する命令）を使っていれば、ここに現れる。現れないので、省略はない。

保証の範囲は設計モデルである。次のことは、この3つのファイルの対象ではなく、別の手法で扱う（`verif/README.md` 2節）。

| 対象でないこと | 扱う手法 |
|---|---|
| 実装がモデルに従うこと | TLA+ の実装モデル、CBMC、QEMU |
| 検証関数が何を確かめるか | CBMC（V1、V2） |
| 定理の前提が空虚でないこと（エンクレーブに入る遷移などが実際に起きること） | TLA+ の到達可能性の検査 |

## 付録 A. タクティクの一覧

3つのファイルに現れるタクティクを、種類ごとにまとめる。

### 仮定と結論の出し入れ

| タクティク | 意味 |
|---|---|
| `intro x`、`intros x y H` | 結論の先頭の `forall x` や前提 `A ->` を、名前を付けて仮定に移す。名前を省くと Rocq が付ける |
| `intros [A B]`、`intros [A \| B]` | 移すと同時に分解する。`[A B]` は `/\` や `exists` を2つに、`[A \| B]` は `\/` を2つのゴールに分ける。`_` は捨てる |
| `exact t` | 結論は `t` そのものである |
| `apply t`、`eapply t` | 結論が `t` の結論と合うので、`t` の前提を新しいゴールにする。`eapply` は、決まらない変数を後回しにする |
| `assumption`、`eassumption` | 結論と同じ仮定がある |
| `pose proof t as H` | 証明 `t` を、仮定 `H` として加える |
| `assert (H : P) by t`、`assert (H : P). { … }` | `P` を先に示し、仮定 `H` として加える |
| `specialize (H a)` | 仮定 `H : forall x, …` や `H : A -> B` に `a` を渡し、`H` をその結果に置き換える |
| `clear H` | 仮定 `H` を消す |

### 分解と場合分け

| タクティク | 意味 |
|---|---|
| `destruct t` | `t` の形で場合分けする。`t` が `A /\ B` の証明なら2つの仮定に、`A \/ B` の証明なら2つのゴールに、列挙型の値なら値ごとのゴールに分ける |
| `destruct t as [a b \| c]` | 分けたものに名前を付ける。`\|` が場合の区切り |
| `destruct t eqn:K` | どの場合かを、等式 `K : t = …` として残す。`eqn:?` は名前を Rocq に任せる |
| `induction 1`、`induction 1 as […]` | 結論の1つ目の前提についての帰納法 |
| `constructor` | 結論を、その型の規則（コンストラクタ）で作る。レコードなら、フィールドごとのゴールに分かれる |
| `split` | 結論 `A /\ B` や `A <-> B` を2つのゴールに分ける |
| `left`、`right` | 結論 `A \/ B` の左、右を示す |
| `exists a` | 結論 `exists x, P` を、`x` を `a` として示す |
| `injection H as ?` | `H : C a = C b` から `a = b` を取り出す |
| `exfalso` | 結論を `False` に変える（仮定が矛盾することを示す） |

### 計算と書き換え

| タクティク | 意味 |
|---|---|
| `unfold f`、`unfold f in H`、`unfold f in *` | 定義 `f` を中身に置き換える。`in *` はゴールとすべての仮定で行う |
| `cbn`、`cbn in *`、`cbn [f g] in *` | 計算して簡単にする。`[f g]` は、展開する定義を `f`、`g` に限る |
| `subst` | `x = t` の形の仮定を使って、変数 `x` を `t` に置き換える |
| `rewrite H`、`rewrite <- H` | 等式 `H : a = b` で、結論の `a` を `b` に（`<-` は `b` を `a` に）書き換える。`H` に前提があれば、新しいゴールになる |

### 自動証明

| タクティク | 意味 |
|---|---|
| `auto`、`eauto` | 仮定と基本的な規則を組み合わせて探す |
| `congruence` | 等式と不等式の推論。異なるコンストラクタは等しくないこと（`FRESH <> INVALID`）と、コンストラクタの引数が等しいことも使う |
| `discriminate` | 異なるコンストラクタの等式（`FRESH = INVALID`）が仮定か前提にある |
| `contradiction` | 仮定が矛盾している（`False`、または `P` と `~ P`） |
| `tauto` | 命題論理 |
| `intuition t` | 命題論理で分解し、残りを `t` で示す |
| `firstorder` | 一階述語論理 |

### 組み合わせ

| 書き方 | 意味 |
|---|---|
| `a; b` | `a` を行い、できたすべてのゴールに `b` を行う |
| `a; [b \| c \| d]` | `a` でできたゴールに、順に `b`、`c`、`d` を行う。空欄は何もしない。`..` は残りのゴールを表す |
| `try a` | `a` を試す。失敗したら何もしない |
| `repeat a` | `a` を、失敗するか変化がなくなるまで繰り返す |
| `first [a \| b]` | `a` を試し、失敗したら `b` を試す |
| `solve [a \| b]` | `a`、`b` のうち、ゴールを完全に解決できたものを採用する。なければ失敗 |
| `fail` | 必ず失敗する |
| `all: a`、`1,4: a` | すべてのゴール、1 番目と 4 番目のゴールに `a` を行う |
| `-`、`+`、`*` | ゴールを1つずつ区切る記号。入れ子の深さで使い分ける |
| `{ … }` | 1つのゴールの証明を囲む |
| `match goal with \| H : P \|- Q => a end` | 仮定 `H : P` と結論 `Q` の形に合うものを探して `a` を行う。`?x` は合った部分に付ける名前、`_` は何でも。合うものが複数あれば、`a` が成功するまで順に試す。`lazymatch` は最初に合ったものだけを試す |
| `context [t]` | 「`t` をどこかに含む」という形 |
| `type of t` | `t` の型 |
| `fresh` | まだ使われていない名前を作る |
| `ltac:(a)` | タクティク `a` を、別のタクティクの引数として渡す |

## 付録 B. 名前の索引

### `ADM.v`

| 名前 | 種類 | 行 | 節 |
|---|---|---|---|
| `Hart`、`EID`、`Data`、`Meta`、`hart_eq_dec`、`eid_eq_dec`、`Zero`、`WF` | パラメータ | 27〜35 | 1.2 |
| `EState`、`Share`、`Perm`、`Phase`、`StopKind`、`Ctx` | 型 | 38〜51 | 1.3 |
| `St`、`mkSt` と 11 個のフィールド | 型 | 53〜66 | 1.4 |
| `updE`、`updH` | 関数 | 69〜72 | 1.5 |
| `HostPerm`、`PermLeq`、`WFo`、`kind_of` | 関数、述語 | 75〜98 | 1.5 |
| `init` | 状態 | 101 | 1.6 |
| `do_create` 〜 `do_adv_write`（12 個） | 関数 | 111〜186 | 1.7 |
| `Adversarial` | 述語 | 189 | 1.8 |
| `step`、`S_Create` 〜 `S_AdvWrite`（15 個） | 関係と規則 | 197〜246 | 1.9 |
| `reachable`、`R_init`、`R_step` | 述語と規則 | 249〜251 | 1.10 |
| `KeepKind` | 述語 | 260 | 1.11 |
| `Inv`、`i_l1a` 〜 `i_l10`（13 個） | 述語と条件 | 263〜300 | 1.11 |
| `pose_new`、`inst`、`leaf`、`fwd`、`cases`、`unfold_all`、`fin`、`crush` | タクティク | 305〜388 | 1.12 |
| `inv_init` | 補題 | 392 | 1.13 |
| `L1a` 〜 `L10`（13 個） | タクティク | 408〜420 | 1.14 |
| `p_l1a` 〜 `p_l10`（13 個） | 補題 | 422〜476 | 1.14 |
| `inv_step` | 補題 | 478 | 1.14 |
| `inv_reachable` | 定理 | 487 | 1.15 |
| `L1_RunnerConsistent` | 定理（L1） | 505 | 1.16 |
| `L2_InitialProtection` | 定理（L2） | 514 | 1.16 |
| `L3_NoAccessDuringValidation` | 定理（L3） | 519 | 1.16 |
| `L4_ExclusiveWhileRunning` | 定理（L4） | 526 | 1.16 |
| `L5_OnlyExplicitGrant` | 定理（L5） | 538 | 1.16 |
| `L6_NoGrantWithoutShare` | 定理（L6） | 549 | 1.16 |
| `L7_ZeroedBeforeRelease` | 定理（L7） | 556 | 1.16 |
| `L8_PendingValidation` | 定理（L8） | 563 | 1.16 |
| `L9_FreshMetadata` | 定理（L9） | 574 | 1.16 |
| `L10_ContentsPreserved` | 定理（L10） | 580 | 1.16 |
| `E1_Confidentiality` | 定理（E1） | 588 | 1.16 |
| `enter_from_validation` | 補題 | 622 | 1.17 |
| `E1_RevokedBeforeEnter` | 定理（E1、進入時） | 639 | 1.17 |
| `E2_Integrity` | 定理（E2） | 657 | 1.17 |

### `ADMRegions.v`

| 名前 | 種類 | 行 | 節 |
|---|---|---|---|
| `Addr`、`SMRegion` | パラメータ | 36〜42 | 2.2 |
| `Region`、`Empty`、`Disjoint`、`Union` | 型、述語、関数 | 62〜65 | 2.4 |
| `Rg`、`mkRg`、`epm`、`adm` | 型 | 67〜70 | 2.4 |
| `Prot`、`setR`、`emptyR` | 関数 | 73〜80 | 2.4 |
| `NoOverlap` | 述語 | 84 | 2.4 |
| `stepR`、`SR_Create`、`SR_DestroyFree`、`SR_Other` | 関係と規則 | 95〜106 | 2.5 |
| `reachableR`、`RR_init`、`RR_step` | 述語と規則 | 109〜111 | 2.5 |
| `stepR_step`、`reachableR_reachable` | 補題 | 114、122 | 2.6 |
| `step_cases` | 補題 | 135 | 2.7 |
| `K1_RegionsDisjoint`、`K_RegionsFollowLifecycle` | 述語 | 165、170 | 2.8 |
| `K1_reachable` | 補題 | 176 | 2.9 |
| `lifecycle_reachable` | 補題 | 198 | 2.10 |
| `MPerm`、`EpmPerm`、`MatchPerms` | 型、関数、述語 | 217〜231 | 2.11 |
| `SMNotShadowed`、`EPMIsolated`、`ADMPermFaithful` | 補題 | 242、250、265 | 2.12 |
| `K1_RegionsDisjoint_holds` | 定理（K1） | 283 | 2.13 |
| `K_RegionsFollowLifecycle_holds` | 定理 | 287 | 2.13 |
| `K2_SMNotShadowed` | 定理（K2） | 291 | 2.13 |
| `K_EPMIsolated`、`K_ADMPermFaithful` | 定理 | 297、303 | 2.13 |
| `reachableR_inv` | 定理 | 311 | 2.13 |
