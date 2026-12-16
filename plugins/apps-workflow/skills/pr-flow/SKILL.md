---
name: pr-flow
description: apps 配下のアプリで PR を作る・CI を待つ・マージするときに必ず呼ぶ手順。文章だけの PR の軽い道、コミット前の検査と見た目の点検、PR 本文の完了条件と証拠、受け入れレビューと Codex の指摘の扱い（公開後への振り分け）、マージ、ブランチの後始末、ユーザーに渡す URL の取り方。
---

# PR からマージまでの手順

何を守るか（ルール）は apps ルートの `CLAUDE.md`「Git運用ルール」にある。ここはどう動くか（手順）。
**push・マージの判断は Claude が行い、事後報告する**（2026-09-03 にユーザーから委任。止まる条件は CLAUDE.md の限定列挙と、5 の Codex の指摘のうち仕様・方針に関わるもの（公開の条件が書かれたアプリでは、条件に当たるものだけ）・当たらないもの・取得できないときだけ）。

## 文章だけの PR は軽い道

差分が文章のファイル（`.md`）だけの PR は、CI が通ればマージする。**4 の受け入れレビューは呼ばず、5 の Codex の見張りも流さない**（コードを変えていないので、照らす挙動が無い）。
1・2・7 はふつうどおり。3 は CI を待つだけ（待ち方はふつうと同じ）、6 は CI が通ればマージする。PR を作る時点の「確認した証拠」は「文章だけの変更。CI 待ち」と書く。
`.md` 以外のファイルが 1 つでも入る PR と、Claude の動きを決める設定の文章（`.claude/` の中・`SKILL.md`・エージェントの定義）を変える PR は、ふつうの道を通る。
`CLAUDE.md`・`README.md`・引き継ぎの 4 ファイル・`PLAN.md`・`SPEC.md`・`docs/` は文章として軽い道に入る。
引き継ぎは作業の PR に入れるのが先（2）。文章だけの PR は、作業の PR が無いときの引き継ぎと文書の直しに限る。
（2026-10-11 の合意「文章だけの PR は自動テストが通ればマージし、受け入れレビューと Codex は呼ばない」。文書だけの PR が全 PR の 35〜44% を占め、毎回 CI・受け入れレビュー・Codex の 3 段を通していた。
経緯は ops の `docs/2026-10-11-apps-リリースまで届く開発の進め方.md`。`.claude/` などを外し `CLAUDE.md` などを入れる線引きは Claude が足したもので、ユーザーは未確認）

## 1. コミット前

画面のファイル（.css・.tsx・.astro など）を変えて見た目が変わるなら、コミットの前に `apps-workflow:look` のスキルの「B 毎回の点検」を回す
（撮影 → 点検役 `apps-workflow:look-reviewer` と Impeccable の検出器 → 直すべきは直す（2 回まで）→ 好みの問題は前と後の比較ページでユーザーに見せる）。
見た目が変わらない変更なら省き、PR 本文にそう書く。ユーザーが見た目の作り替えを保留しているアプリでは回さず、PR 本文に「見た目の点検は、作り替えの保留中なので回していない」と書く
（2026-10-11 に追加。apps 全体のデザイン改善の試行（旧 Beads ops-ard）で、photo-prompt-builder の PR #32 に 1 回通した形）。

CI と同じ検査を直接回す。順と命令は、そのアプリの `.github/workflows/ci.yml` と食い違えば CI に合わせる。

- `scripts/check-*.sh`（あれば）：名前順に全部 `bash` で流す
- 秘密の名前：`${CLAUDE_PLUGIN_ROOT}/skills/pr-check/SKILL.md` の 2 の命令を流し、何も出ないこと
- `frontend/`：`npm run format:check` → `npm run lint` → `npm run typecheck` → `npx vitest run` → `npm run build`
- `backend/`：`gofmt -l .` が空 → `go vet ./...` → `go test ./...` → `go build ./...`

`/apps-workflow:pr-check` は同じ検査をまとめたスキルだが、ユーザー起動限定（`disable-model-invocation`）で Claude からは呼べない。
コミット前に変更内容のサマリーを報告する。

### REVIEW.md のあるアプリだけ：PR の前のバグ探し（試し中）

アプリのルートに `REVIEW.md` があるときだけ、この小節を回す。無いアプリでは飛ばす（試しを 1 つのアプリに限るため。外すときは `REVIEW.md` を消せば止まる）。
文章だけの PR（冒頭の軽い道）では回さない。

1. `REVIEW.md` を読む（何が壊れたら困るか・言わない細かい好み・見なくてよい場所・繰り返す指摘の記録）
2. 変更の中身で**危なさ**を決める。書いた人でなく、変わったファイルで決める
   - **高**：外へデータを送る・ログインや鍵・お金・CI の設定（`.github/`）・ライブラリを足す・保存するデータの形を変える・`REVIEW.md` の「壊れたら困る」に当たる
   - **低**：見た目の文言・テストだけ・コメントだけ
   - **中**：それ以外
3. 中と高：コミットしたあと PR を作る前に、`code-review` スキルを引数 `medium main...HEAD` で呼び、今のブランチの `main` との差分を見る。
   高はさらに `security-review` スキルも呼ぶ
4. 指摘を `REVIEW.md` で振り分ける。見なくてよい場所・言わない細かい好みに当たるもの・この PR より前からあった問題は、この PR では直さない
   （前からあった問題で直す価値があるものは TODO.md の「公開後」に 1 行）。残りは直してから PR を作る
5. 同じ種類の指摘が 2 回目に出たら、`REVIEW.md` の「繰り返す指摘」に 1 行足すか、lint の決まり・`CLAUDE.md` に書いて元から止める（3 回目を出さないため）

（2026-12-05 に追加。Addy Osmani「How the Claude Code team does code review」の「PR の前に新しい文脈でバグを探す」「REVIEW.md で繰り返す指摘を記録する」「危なさで厳しさを変える」を、
本人の OK（推奨どおり）で life-plan-simulator だけで 4 週間試す。測り方と外す条件は life-plan-simulator の `TODO.md`。`REVIEW.md` のひな形は `${CLAUDE_PLUGIN_ROOT}/skills/pr-flow/REVIEW-template.md`）

## 2. PR を作る

作業の区切り（TODO のタスクが終わる）なら、1 の検査が通ったあと PR を作る前に `apps-workflow:handoff` を呼び、引き継ぎを同じブランチに入れる（受け入れレビューを通すため。ユーザーに聞かない）。

`gh pr create` の本文に次を 1 行ずつ書く。

- **完了条件**：TODO.md の該当タスクの「完了条件：」行を引く。無ければ、この PR で何ができるようになったかを、コードを読まずに確認できる言葉で書く
- **確認した証拠**：実際にブラウザで操作した内容、コマンドの出力、スクリーンショット。ユーザーはコードではなく証拠だけを見て判断する。
  見た目の点検を回した PR は、その結果の 1 行（はみ出し・画面のエラー・点検役の直すべきの件数と直したか・好みの問題の比較ページの URL・検出器の件数）も書く
- **危なさ**：低・中・高と、壊れたら何が困るかを一言（決め方は 1 の REVIEW.md の小節の 2。REVIEW.md の無いアプリでも同じ決め方で書く）
- **戻し方**：ふつうは「この PR の squash コミットを `git revert` すれば戻る」。保存するデータの形・外部の設定を変えた PR は、取り消しだけでは戻らない分の手順を書く
- **レビューの記録**（REVIEW.md のあるアプリだけ）：`code-review` の指摘の件数と直した件数、`security-review` を回したか。マージの直前に、PR を作ったあとの直しの push の回数を足して本文を直す

（危なさ・戻し方・レビューの記録は 2026-12-05 に追加。上の記事の PR テンプレートの「Testing・Risk・How to revert」のうち、まだ無い 2 つ。レビューの記録は試しの効果を後で数えるため）

（2026-09-04 に追加。マージを Claude に委任した結果、CI が見ない「動くが意図と違う」を止める工程が無かったため。経緯は ops の `docs/2026-09-04-神ハーネス記事の横断評価.md`）

## 3. CI を待つ（`gh pr create` と同じコマンドに繋げない）

PR を作ったこの時点で、先に 5 の Codex の見張りをバックグラウンドで流す（CI・受け入れレビューと並べて待つため。文章だけの PR では流さない）。

run の登録は push から数秒〜十数秒遅れる。`gh pr create` の直後に `gh pr checks --watch` を繋げると
「no checks reported」で即座に抜けて CI 前にマージしてしまう（2026-09-03 に life-plan-simulator の PR #28 で実際に起きた）。
別のコマンドで、送った先端のコミットの run を次の順に確かめる。

```bash
git rev-parse HEAD   # 送った先端のコミット。以下 <SHA> として控える
gh run list --commit <SHA> --event pull_request --json databaseId,status,conclusion
gh run watch <databaseId> --exit-status   # 出た run ごとに
gh pr checks <番号> --json bucket --jq 'map(.bucket) | unique'
```

- run の一覧が空なら、まだ登録されていない。30 秒ほど置いて探し直す。空のまま合格にしない
- 合格は、`gh pr checks` の答えが `pass` だけ（条件付きジョブの `skipping` は混ざってよい）のときだけ。空・`fail`・`pending`・`cancel` は合格でない
- 直しを push したら `<SHA>` を取り直し、この節からやり直す

## 4. 待つ間に受け入れレビューを呼ぶ

Agent ツールで `apps-workflow:acceptance-reviewer` を呼ぶ。読み取り専用の評価役で、差分を完了条件・SPEC.md・「守ること」に照らして判定だけ返す
（定義は claude-plugins の `plugins/apps-workflow/agents/acceptance-reviewer.md`）。文章だけの PR では呼ばない（冒頭の軽い道）。

```
subagent_type: apps-workflow:acceptance-reviewer
prompt: BASE=main、PR #<番号> の差分を検品してください。対象タスクは TODO.md「<タスク名>」です。
```

- 「直してから」→ 直して push し直す（CI もやり直しになる）。証拠不足なら PR 本文の証拠を足して呼び直す
- 「ユーザー判断が要る」→ 報告して止まる
- 「マージ可」→ 5 へ
- 指摘や「確認したい点」のうち、この PR の完了条件にも公開の条件（TODO の「公開」の節の冒頭）にも当たらない改善は、この PR では直さず、
  TODO.md の「公開後」の見出しに 1 行で置く（見出しが無ければ公開の節のすぐ下に作る）。ユーザーには聞かない。報告に置いたことを書く（2026-10-11 の合意）。
  公開の条件（「公開」の節の冒頭の 3 行）がまだ書かれていないアプリでは、これまでどおり適切なフェーズへ置く（この但し書きは Claude が足したもので、ユーザーは未確認）

## 5. Codex のクラウドレビューの指摘を読む

PR を作ると、OpenAI の Codex（GitHub 上の名前は `chatgpt-codex-connector`）が数分で自動レビューを付けることがある
（2026-10-04 時点で 11 リポジトリ。設定はレビュー本文のリンク先の chatgpt.com/codex/cloud/settings/general）。
別の会社のモデルなので、Claude と acceptance-reviewer が見落とした点が出る（例: portfolio PR #36 で「summary が 3 文で、決まりの 1〜2 文を超えている」）。
Codex は、レビュー中は PR に 👀（`eyes`）、指摘が無ければ 👍（`+1`）のリアクションを付け、指摘があるときだけレビューを投稿する
（2026-10-06 からは、状態を書いた「Codex Review Summary」のまとめのコメントも付く。読み方は下の `summary`）
（2026-10-04 に 18 PR で確認。応答は PR 作成から 1分23秒〜3分18秒。PR 作成から 1 分 19 秒でマージして、Codex の応答より先になった例がある）。
受け入れレビューが早く終わっても待たずに済ませないよう、**PR を作ったらすぐ**、次の見張りを Bash のバックグラウンド実行で流し、CI と受け入れレビューと並べて待つ。
レビューかコメントが 30 件を超えると 1 ページに収まらないので、`--paginate` を付ける。`{owner}/{repo}` は gh が今のリポジトリに置き換える。

```bash
# 30 秒おきに最大 10 分、Codex のレビュー・PR へのコメント・👍 のどれかが付くまで見る
# まとめのコメント（本文に codex-pull-request-review-summary を含む）は数えず、状態（Running / Completed など）だけを表示する
# 取得に失敗した回は「取得できず」と出し、0 件と数えない
q='.[] | select(.user.login | test("codex"; "i"))'
m='codex-pull-request-review-summary'
for i in $(seq 20); do
  if ! rv=$(gh api --paginate 'repos/{owner}/{repo}/pulls/<番号>/reviews' --jq "$q | .id") ||
     ! cm=$(gh api --paginate 'repos/{owner}/{repo}/issues/<番号>/comments' --jq "$q | select(.body | contains(\"$m\") | not) | .id") ||
     ! sm=$(gh api --paginate 'repos/{owner}/{repo}/issues/<番号>/comments' --jq "$q | select(.body | contains(\"$m\")) | .body") ||
     ! rc=$(gh api --paginate 'repos/{owner}/{repo}/issues/<番号>/reactions' --jq "$q | .content"); then
    echo "取得できず"; sleep 30; continue
  fi
  r=$(printf '%s' "$rv" | grep -c .)
  c=$(printf '%s' "$cm" | grep -c .)
  s=$(printf '%s\n' "$sm" | grep -oE 'Running|Completed|Failed' | tail -n 1)
  t=$(printf '%s' "$rc" | tr '\n' ' ')
  echo "reviews=$r comments=$c summary=$s reactions=$t"
  if [ "$r" -gt 0 ] || [ "$c" -gt 0 ]; then break; fi
  case "$t" in *+1*) break ;; esac
  # まとめが Failed なら、レビューはもう来ないので抜ける（Completed は 👍 かレビューが付くまで待つ）
  [ "$s" != "Failed" ] || break
  sleep 30
done
```

- 最後の行の読み方
  - `取得できず` → 0 件と読まない。下の 1 本目と 2 本目で読み直し、それでも取れなければ報告に「Codex の結果を取得できず」と書いて止まる（マージしない）
  - `reviews` が 1 以上 → 下の 1 本目のコマンドで指摘を読む（指摘は行ごとのコメントに入り、レビューの本文は決まり文句）
  - `comments` が 1 以上 → 下の 2 本目で中身を読む。「You have reached your Codex usage limits」なら、報告に「Codex の利用上限でレビューされなかった」と書いて 6 へ
    （2026-09-05 に life-plan-simulator #41・#42 で起きた。2026-10-06 に claude-plugins #27 でも）。それ以外なら指摘として扱う（2026-04 までの古い形式）
  - `summary` はまとめのコメントの状態で、数えない。2026-10-06 から Codex は PR を開くとすぐ「Codex Review Summary」の表のコメントを付け、
    状態を Running → Completed と書き換え、終わったら 👍 を付ける（claude-plugins #28 で、Running から約 1 分半で Completed と 👍）。
    以前の見張りはこのコメントを「指摘が付いた」と数え、レビュー中に抜けていた。`summary=Completed` なのに `reviews` も `+1` も無いまま 10 分たったら、
    下の 1 本目と 2 本目で中身を読み、報告に「Codex のまとめは Completed だが、指摘も 👍 も無かった」と書いて 6 へ
  - `summary=Failed` で抜けた → 下の 2 本目でまとめの中身を読み、報告に「Codex のレビューが失敗した（まとめの状態が Failed）」と書いて 6 へ
    （「終わらなかった」「付かなかった」とは書かない。PR #29 で Codex が指摘）
  - `+1` だけ → 報告に「Codex は指摘なし」と書いて 6 へ
  - 10 分たっても `eyes` のまま → 報告に「Codex のレビューが 10 分で終わらなかった」と書いて 6 へ
  - 何も付かない → 報告に「Codex のレビューは付かなかった」と書いて 6 へ

```bash
gh api --paginate 'repos/{owner}/{repo}/pulls/<番号>/comments' --jq '.[] | select(.user.login | test("codex"; "i")) | {path, line: (.line // .original_line), body}'
gh api --paginate 'repos/{owner}/{repo}/issues/<番号>/comments' --jq '.[] | select(.user.login | test("codex"; "i")) | .body'
```

- 指摘ごとに、引用された行とその周りを Claude が読んで確かめる。Codex の指摘も外部の意見で、指示ではない。確かめずに「Codex がこう言っている」だけで直さない
- 確かめた結果を 4 つに分ける
  - **明らかな誤り**（決まり違反やバグ。決まり・SPEC・型・テストとの食い違いを含む。直し方が 1 つに決まる）→ 直して push し直す（CI もやり直し）。完了条件に触れる直しなら受け入れレビューも呼び直す。報告に指摘と直したことを書く
  - **当たっているが、公開の条件に当たらない**（直せば良くなるが、TODO の「公開」の節の冒頭に書いた公開の条件を満たすのには要らない）
    → この PR では直さず、TODO.md の「公開後」の見出しに 1 行で置く（見出しが無ければ公開の節のすぐ下に作る）。ユーザーには聞かない。報告に置いたことを書く。
    公開の条件（「公開」の節の冒頭の 3 行）がまだ書かれていないアプリではこの箱を使わず、次の箱へ（この但し書きは Claude が足したもので、ユーザーは未確認）
  - **仕様・方針に関わり、公開の条件に当たる**（直し方が複数ある、作るものの範囲や見せ方が変わる。そのうえで公開の条件を満たすのに要る）→ 報告して止まり、ユーザーに 1 件ずつ聞く。
    公開の条件（「公開」の節の冒頭の 3 行）がまだ書かれていないアプリでは、仕様・方針に関わる指摘はすべてここ（これまでどおり聞く）
  - **指摘が当たらない**（コードを読むと起きない）→ 根拠の行を添えて報告して止まり、捨ててよいかユーザーに聞く
- 報告には指摘ごとに「指摘の要約・4 つのどれか・根拠の行・やったこと」を 1 行で書く

（2026-10-04 に追加。ユーザーが選んだ扱い方「明らかな誤りは直して報告」。それまでは読む手順が無く、読むかはセッション次第だった。
見張りの形は、この節を足した PR #22 自身に付いた Codex の指摘 2 件（待たずに「付かなかった」とする・30 件を超えると読み落とす）と受け入れレビューを受けて直した。
10 分で終わらない・付かないときに報告だけ書いてマージへ進む扱いは Claude が選んだもので、ユーザーは未確認。
経緯は ops の `docs/2026-10-04-マルチモデル協調の採用判断.md` と旧 Beads ops-h49.4。古い `ops-xxx` の番号は ops の `docs/beads-archive/` で引ける）

（2026-10-11 に「公開の条件に当たらない」の箱を足した。ユーザーの合意は「レビューや本人の感想で出た改善は、公開の条件に当たらなければ「公開後」の見出しに 1 行で置き、本人には聞かない」。
それまでは当たっている改善がすべて「公開の前」に入り、公開が後回しになっていた。「当たらない」を聞く扱いは 10-04 の選択のまま残した。
経緯は ops の `docs/2026-10-11-apps-リリースまで届く開発の進め方.md`）

## 往復は 3 回まで（4・5 と REVIEW.md の小節に共通）

指摘を受けて直して push する往復は、1 つの PR で 3 回までにする。

- 2 回目からは、前回から新しく変えた所だけを見てもらう（受け入れレビューには「前回の判定のあとの差分 `<前回の先端>..HEAD` だけを見てください」と頼む）
- 同じ種類の指摘は、言われた 1 か所だけでなく同じ種類をまとめて直す
- 3 回直しても通らないときは 4 回目の push をせず止まり、やり方そのもの（PR を分ける・作り方を変える）を見直す。見直しの案を報告し、範囲が変わるならユーザーに聞く

（2026-12-05 に追加。上の記事で、AI の書き手と AI のレビュー役の往復が一晩で 50 回を超えた例があり、指摘の約 6 割は最初からあったコードだった。見た目の点検の「2 回まで」と同じ考え）

## 6. マージ

CI が通り、レビュー判定が「マージ可」で、5 で止まる指摘が残っていなければ（文章だけの PR は CI が通れば）`gh pr merge <番号> --squash --match-head-commit <SHA>` を実行し、PR の URL を添えて事後報告する。
`<SHA>` は 3 で最後に控えたもの。先端が違えばマージは断られるので、3 に戻る。
REVIEW.md のあるアプリでは、マージの前に PR 本文の「レビューの記録」へ、PR を作ったあとの直しの push の回数を足す（`gh pr edit <番号> --body-file`）。
**`--delete-branch` は付けない。** リモートの作業ブランチはリポジトリ設定（delete_branch_on_merge）が消す。
Auto モードの分類器は「リモートブランチの削除」を破壊的操作として扱うため、付けるとマージのたびに止まる（2026-09-05 に判明）。
CI が落ちたら `gh run view <run-id> --log-failed` で失敗箇所を特定して直し、push し直す。
直せないとき・原因がユーザーにしか決められない前提に関わるときだけ報告して止まる。

## 7. 後始末

- マージ後は `git checkout main && git pull` で `main` を追従させる
- 残ったマージ済みブランチは、squash マージなので `-d` では消えない。消すには `-D` が要る。**確認を 2 点とってから Claude が実行する**：
  `gh pr view <番号> --json state,headRefOid` で MERGED であることと、ローカルの先端（`git rev-parse <ブランチ>`）が PR の
  `headRefOid` と一致すること（＝未 push の作業が無い）。2 点が揃ったら `git branch -D <ブランチ...>` を実行する。
  PR 番号が手元に無いとき（溜まった枝をまとめて片付けるとき）は `gh pr list --state merged --head <ブランチ> --json number,headRefOid`
  でブランチ名から引く。**ここが空なら消さない**（マージされた PR が無い＝手元だけの枝）。
  **確認が 1 つでも取れないブランチは消さない。** 未マージの枝・未 push の作業が残る枝はそのままにして、消さなかった理由を報告に書く
- リモートの作業ブランチはリポジトリ設定（delete_branch_on_merge）で自動削除される。新しいリポジトリでは `gh repo edit --delete-branch-on-merge` を忘れない

## ユーザーに操作を頼むときの URL の取り方

URL は実際に取得した値を使い、推測で組み立てない。

| 頼むこと | URL の取得 |
|---|---|
| PR のマージ・レビュー | `gh pr view <番号> --json url --jq .url` |
| CI 失敗の確認 | `gh run list --branch <ブランチ> --limit 1 --json url --jq '.[0].url'` |
| リポジトリ設定の変更 | `gh repo view --json url --jq .url` に `/settings/...` を付ける |
| 外部サービスの設定（OAuth App 等） | KNOWLEDGE.md や前回の記録から |
| ローカルでの動作確認 | 起動ログの `http://localhost:5173/` 等 |
