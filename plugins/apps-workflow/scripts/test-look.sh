#!/usr/bin/env bash
# 見た目の点検の道具（hooks/look-notice.sh・scripts/look.mjs・config/look-tools.json・look スキル）の回帰テスト
#
# 使い方： bash test-look.sh
# ブラウザも外部の道具（Impeccable・Google の DESIGN.md の検査）も呼ばない。撮影の本番は look スキルの手順で、手元で確かめる
# 出力：  1 件ごとに ok / NG。NG が 1 件でもあれば exit 1
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PLUGIN="$SCRIPT_DIR/.."
HOOK="$PLUGIN/hooks/look-notice.sh"
LOOK="$SCRIPT_DIR/look.mjs"
failures=0
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

# 結果を 1 行で出し、NG を数える
check() {
  local name="$1"; shift
  if "$@"; then
    echo "ok  $name"
  else
    echo "NG  $name"
    failures=$((failures + 1))
  fi
}

# フックに編集のイベントを渡し、出力（知らせの JSON か空）を返す
run_hook() {
  local project="$1" file="$2" session="$3"
  jq -n --arg f "$file" --arg s "$session" '{tool_input: {file_path: $f}, session_id: $s}' |
    CLAUDE_PROJECT_DIR="$project" TMPDIR="$WORK/tmp" bash "$HOOK"
}

# 知らせが出たか
notified() {
  [ -n "$(run_hook "$@")" ]
}

# 知らせが出なかったか
silent() {
  [ -z "$(run_hook "$@")" ]
}

# 知らせの文に指定の文字列があるか
notice_has() {
  local text="$1"; shift
  run_hook "$@" | jq -r '.hookSpecificOutput.additionalContext' | grep -qF -- "$text"
}

# jq の条件が真か（結果の true は出さない）
jq_true() {
  jq -e "$@" > /dev/null
}

# 知らせが PostToolUse の additionalContext の形か
notice_shape() {
  run_hook "$@" | jq -e '.hookSpecificOutput.hookEventName == "PostToolUse" and (.hookSpecificOutput.additionalContext | length > 0)' > /dev/null
}

# コマンドの終了コードが期待どおりか
exit_is() {
  local want="$1"; shift
  "$@" > /dev/null 2>&1
  [ "$?" -eq "$want" ]
}

# コマンドの出力に指定の文字列があるか
output_has() {
  local text="$1"; shift
  "$@" 2>&1 | grep -qF -- "$text"
}

# --- フック ---
APP="$WORK/app"
BARE="$WORK/bare"
mkdir -p "$APP/frontend/src" "$BARE/src" "$WORK/tmp"
: > "$APP/DESIGN.md"

check "画面の CSS を変えたら知らせる" notified "$APP" "$APP/frontend/src/index.css" s1
check "知らせは PostToolUse の additionalContext" notice_shape "$APP" "$APP/frontend/src/App.tsx" s2
check "同じセッションの 2 回目は知らせない" silent "$APP" "$APP/frontend/src/App.tsx" s1
check "別のセッションではまた知らせる" notified "$APP" "$APP/frontend/src/App.tsx" s3
check "DESIGN.md があれば、読むことを知らせる" notice_has "DESIGN.md にあります" "$APP" "$APP/frontend/src/App.tsx" s4
check "知らせに点検のスキル名がある" notice_has "apps-workflow:look" "$APP" "$APP/frontend/src/App.tsx" s5
check "DESIGN.md が無ければ、作ることを知らせる" notice_has "DESIGN.md）がまだありません" "$BARE" "$BARE/src/pages/index.astro" s6
check "リポジトリ直下のサイト（astro）でも知らせる" notified "$BARE" "$BARE/src/layouts/Base.astro" s7
check "TypeScript だけのファイル（.ts）は知らせない" silent "$APP" "$APP/frontend/src/prompt/build.ts" s8
check "テスト（.test.tsx）は知らせない" silent "$APP" "$APP/frontend/src/App.test.tsx" s9
check "E2E のフォルダは知らせない" silent "$APP" "$APP/frontend/e2e/page.tsx" s10
check "ビルドの成果物（dist）は知らせない" silent "$APP" "$APP/frontend/dist/index.html" s11
check "依存（node_modules）は知らせない" silent "$APP" "$APP/frontend/node_modules/x/a.css" s12
check "開発ダッシュボード（dashboard/）は知らせない" silent "$APP" "$APP/dashboard/index.html" s13
check "Markdown は知らせない" silent "$APP" "$APP/DESIGN.md" s14
check "プロジェクトの外は知らせない" silent "$APP" "$WORK/other/index.css" s15
check "file_path が無ければ何もしない" silent "$APP" "" s16
check "session_id が無ければ毎回知らせる（1 回目）" notified "$APP" "$APP/frontend/src/a.css" ""
check "session_id が無ければ毎回知らせる（2 回目）" notified "$APP" "$APP/frontend/src/a.css" ""

# 同じリポジトリの別の作業フォルダ（git worktree）。リポジトリの本体には DESIGN.md が無く、作業フォルダのブランチにだけある
G=(git -c user.name=test -c user.email=test@example.com -c init.defaultBranch=main -c commit.gpgsign=false -c core.hooksPath=/dev/null)
REPO="$WORK/repo"
OTHER="$WORK/other-repo"
mkdir -p "$REPO/frontend/src" "$OTHER/frontend/src"
: > "$REPO/frontend/src/App.tsx"
: > "$OTHER/frontend/src/App.tsx"
"${G[@]}" -C "$REPO" init -q && "${G[@]}" -C "$REPO" add -A && "${G[@]}" -C "$REPO" commit -q -m init
"${G[@]}" -C "$OTHER" init -q && "${G[@]}" -C "$OTHER" add -A && "${G[@]}" -C "$OTHER" commit -q -m init
"${G[@]}" -C "$REPO" worktree add -q "$WORK/repo-wt" -b design
: > "$WORK/repo-wt/DESIGN.md"
"${G[@]}" -C "$REPO" worktree add -q "$REPO/.claude/worktrees/w" -b nested
check "別の作業フォルダ（worktree）で画面を変えても知らせる" notified "$REPO" "$WORK/repo-wt/frontend/src/App.tsx" s20
check "別の作業フォルダでは、その作業フォルダの DESIGN.md を見る" notice_has "DESIGN.md にあります" "$REPO" "$WORK/repo-wt/frontend/src/App.tsx" s21
check "知らせのパスは作業フォルダからの相対パス" notice_has "（frontend/src/App.tsx）" "$REPO" "$WORK/repo-wt/frontend/src/App.tsx" s22
check "プロジェクトの中の作業フォルダ（.claude/worktrees）でも知らせる" notified "$REPO" "$REPO/.claude/worktrees/w/frontend/src/App.tsx" s23
check "本体（git の中）の画面のファイルは今までどおり知らせる" notice_has "DESIGN.md）がまだありません" "$REPO" "$REPO/frontend/src/App.tsx" s24
check "別のリポジトリは知らせない" silent "$REPO" "$OTHER/frontend/src/App.tsx" s25
check "別の作業フォルダでもテストは知らせない" silent "$REPO" "$WORK/repo-wt/frontend/src/App.test.tsx" s26

# Windows の書き方の場所（Windows の Claude Code は C:\Users\…\x.tsx の形で渡す。2026-11-18 にこれで知らせが黙って外れていた）。
# cygpath がある所（Windows の Git Bash）でだけ流す（Linux には cygpath が無く、C:\… の形は来ないため）
if command -v cygpath >/dev/null 2>&1; then
  check "Windows の書き方（C:\\…）のファイルでも知らせる" notified "$APP" "$(cygpath -w "$APP/frontend/src/App.tsx")" s30
  check "プロジェクトの場所も C:\\… の形で来たら知らせる" notified "$(cygpath -w "$APP")" "$(cygpath -w "$APP/frontend/src/App.tsx")" s31
  check "C:/… の形（/ 区切り）でも知らせる" notified "$(cygpath -m "$APP")" "$(cygpath -m "$APP/frontend/src/App.tsx")" s32
  check "Windows の書き方でも、知らせのパスは / 区切りの相対パス" notice_has "（frontend/src/App.tsx）" "$(cygpath -w "$APP")" "$(cygpath -w "$APP/frontend/src/App.tsx")" s33
  check "Windows の書き方でもテストは知らせない" silent "$(cygpath -w "$APP")" "$(cygpath -w "$APP/frontend/src/App.test.tsx")" s34
  check "Windows の書き方でもプロジェクトの外は知らせない" silent "$(cygpath -w "$APP")" "$(cygpath -w "$WORK/other/index.css")" s35
  check "Windows の書き方でも、別の作業フォルダの DESIGN.md を見る" notice_has "DESIGN.md にあります" "$(cygpath -w "$REPO")" "$(cygpath -w "$WORK/repo-wt/frontend/src/App.tsx")" s36
fi

# 画面の種類でないファイル（文書など）では、場所の変換や git の照会をせずに終える。記録だけする偽の git を PATH の先頭に置いて数える
mkdir -p "$WORK/gitspy"
printf '#!%s\necho "git $*" >> "%s"\nexec "%s" "$@"\n' "$(command -v bash)" "$WORK/gitlog" "$(command -v git)" > "$WORK/gitspy/git"
chmod +x "$WORK/gitspy/git"
# 偽の git を通してフックを動かし、git が呼ばれた回数の記録を $WORK/gitlog に残す
run_git_spy() {
  : > "$WORK/gitlog"
  jq -n --arg f "$2" --arg s "$3" '{tool_input: {file_path: $f}, session_id: $s}' |
    PATH="$WORK/gitspy:$PATH" CLAUDE_PROJECT_DIR="$1" TMPDIR="$WORK/tmp" bash "$HOOK" > /dev/null
}
: > "$REPO/README.md"
run_git_spy "$REPO" "$REPO/README.md" s40
check "文書（.md）の編集では git を 1 回も呼ばない" test ! -s "$WORK/gitlog"
run_git_spy "$REPO" "$REPO/frontend/src/App.tsx" s41
check "画面のファイルでは今までどおり git で場所を調べる（偽の git の確かめ）" test -s "$WORK/gitlog"
check "大文字の拡張子（.CSS）は今と同じく知らせない" silent "$APP" "$APP/frontend/src/INDEX.CSS" s42

# --- 表 ---
CONFIG="$PLUGIN/config/look-tools.json"
check "表の道具に版がある" jq_true '.playwright.version and .impeccable.version and .designMd.version and .impeccable.license and .designMd.license' "$CONFIG"
check "表の既定の大きさが sizes にある" jq_true '.defaultSizes - (.sizes | keys) == [] and (.defaultSizes | length > 0)' "$CONFIG"
check "表に Artifact の上限と出典がある" jq_true '.artifact.limitMB > .artifact.stopAtMB and (.artifact.source | length > 0) and (.artifact.checkedAt | length > 0)' "$CONFIG"
check "表に確認日がある" jq_true '.checkedAt | test("^[0-9]{4}-[0-9]{2}-[0-9]{2}$")' "$CONFIG"

# --- look.mjs（ブラウザを使わない部分） ---
check "look.mjs の構文" node --check "$LOOK"
check "--help は終了コード 0" exit_is 0 node "$LOOK" --help
check "知らない命令は終了コード 2" exit_is 2 node "$LOOK" nope
check "shoot の引数が足りなければ終了コード 2" exit_is 2 node "$LOOK" shoot
check "知らない指定は終了コード 2" exit_is 2 node "$LOOK" shoot http://localhost:1/ "$WORK/out" --nope
check "表に無い大きさは終了コード 2" exit_is 2 node "$LOOK" shoot http://localhost:1/ "$WORK/out" --sizes huge
check "page の引数が足りなければ終了コード 2" exit_is 2 node "$LOOK" page
check "contrast：黒と白は 21" output_has "21.00" node "$LOOK" contrast '#000' '#ffffff'
check "contrast：#757575 と白は 4.6（本文の基準を満たす）" output_has "4.61（本文の基準 4.5 以上）" node "$LOOK" contrast '#757575' '#fff'
check "contrast：色の形の誤りは終了コード 2" exit_is 2 node "$LOOK" contrast 'red' '#fff'

# --- 手順書が指すファイル ---
for f in skills/look/SKILL.md agents/look-reviewer.md scripts/look.mjs config/look-tools.json hooks/look-notice.sh; do
  check "$f がある" test -f "$PLUGIN/$f"
done
check "hooks.json に look-notice.sh が登録されている" jq_true '[.hooks.PostToolUse[].hooks[].command] | any(test("look-notice.sh"))' "$PLUGIN/hooks/hooks.json"
check "スキルが撮影に look.mjs を使う" grep -qF 'scripts/look.mjs' "$PLUGIN/skills/look/SKILL.md"
check "スキルが点検役 look-reviewer を呼ぶ" grep -qF 'apps-workflow:look-reviewer' "$PLUGIN/skills/look/SKILL.md"
check "pr-flow が見た目の点検を指す" grep -qF 'apps-workflow:look' "$PLUGIN/skills/pr-flow/SKILL.md"
check "点検役は Edit / Write を持たない" bash -c "sed -n '/^---$/,/^---$/p' '$PLUGIN/agents/look-reviewer.md' | grep '^tools:' | grep -vqE 'Edit|Write'"

echo
if [ "$failures" -gt 0 ]; then
  echo "NG が $failures 件"
  exit 1
fi
echo "すべて ok"
