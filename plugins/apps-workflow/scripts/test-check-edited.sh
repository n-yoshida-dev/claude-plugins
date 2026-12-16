#!/usr/bin/env bash
# 編集後のフック（hooks/check-edited.sh）の回帰テスト
#
# 使い方： bash test-check-edited.sh
# 本物の npm・npx は呼ばない。呼ばれた引数を記録するだけの偽の npm・npx を PATH の先頭に置く
# 確かめること：lint スクリプトの中身に合わせて oxlint か eslint を呼び分けるか（oxlint のアプリで eslint を呼んで毎回失敗していたため）、
#               失敗したときだけ知らせるか、対象の外のファイルで何もしないか、対象の外の種類で git を呼ばないか、
#               型の検査と lint を同時に走らせるか、道具が無いときに「未検査」と分けて知らせるか
# 出力：  1 件ごとに ok / NG。NG が 1 件でもあれば exit 1
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
HOOK="$SCRIPT_DIR/../hooks/check-edited.sh"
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

# 偽の npm・npx・go：引数を記録し、FAKE_FAIL に書いた語が引数にあれば失敗する。
# FAKE_MISSING に書いた語が引数にあれば、npx --no-install で道具が入っていないときの npm の文を出して失敗する。
# FAKE_SYNC にフォルダがあれば、typecheck は lint が終わった印を 5 秒まで待ち、間に合えば「同時」と記録する（lint は印を置く）
mkdir -p "$WORK/bin"
for cmd in npm npx go; do
  cat > "$WORK/bin/$cmd" <<'EOF'
#!/usr/bin/env bash
echo "$(basename "$0") $*" >> "$FAKE_LOG"
if [ -n "${FAKE_SYNC:-}" ]; then
  case " $* " in
    *" typecheck "*)
      i=0
      while [ "$i" -lt 50 ]; do
        if [ -e "$FAKE_SYNC/lint-done" ]; then echo "同時" >> "$FAKE_LOG"; break; fi
        sleep 0.1
        i=$((i + 1))
      done
      ;;
    *" oxlint "*|*" eslint "*) : > "$FAKE_SYNC/lint-done" ;;
  esac
fi
for word in ${FAKE_MISSING:-}; do
  case " $* " in *" $word "*) echo "npm error npx canceled due to missing packages and no YES option: [\"$word@0.0.0\"]"; exit 1 ;; esac
done
for word in ${FAKE_FAIL:-}; do
  case " $* " in *" $word "*) printf '\033[91m偽の %s のエラー\033[0m\n' "$word"; exit 1 ;; esac
done
exit 0
EOF
  chmod +x "$WORK/bin/$cmd"
done

# アプリの形を作る。$1 は package.json の scripts（JSON）
make_app() {
  local dir="$WORK/app-$RANDOM"
  mkdir -p "$dir/frontend/src" "$dir/frontend/node_modules"
  jq -n --argjson s "$1" '{scripts: $s}' > "$dir/frontend/package.json"
  echo "$dir"
}

# フックを動かす。出力（知らせの JSON か空）を返し、偽のコマンドの記録を $WORK/log に残す。
# 4 つ目は偽の道具が「入っていない」とする語（FAKE_MISSING）
run_hook() {
  local project="$1" file="$2" fail="${3:-}" missing="${4:-}"
  : > "$WORK/log"
  jq -n --arg f "$file" '{tool_input: {file_path: $f}}' |
    PATH="$WORK/bin:$PATH" FAKE_LOG="$WORK/log" FAKE_FAIL="$fail" FAKE_MISSING="$missing" CLAUDE_PROJECT_DIR="$project" bash "$HOOK"
}

# 道具を絞った PATH の置き場を作る。フックと偽の道具が使う基本の命令だけを、本物を呼ぶ小さな台本で置く
# （npm・npx・go の本物は入れない）。$1 は置き場の名前、続きは $WORK/bin から写す偽の道具の名前
BASH_ABS="$(command -v bash)"
make_narrow_path() {
  local dir="$WORK/$1" c real
  shift
  mkdir -p "$dir"
  for c in bash cat jq dirname basename git sed head grep mktemp rm cygpath sleep; do
    real="$(command -v "$c")" || continue
    printf '#!%s\nexec "%s" "$@"\n' "$BASH_ABS" "$real" > "$dir/$c"
    chmod +x "$dir/$c"
  done
  for c in "$@"; do cp "$WORK/bin/$c" "$dir/$c"; done
  echo "$dir"
}

# 道具を絞った PATH でフックを動かす（$1 が PATH の置き場）
run_hook_narrow() {
  local narrow="$1" project="$2" file="$3" fail="${4:-}"
  : > "$WORK/log"
  jq -n --arg f "$file" '{tool_input: {file_path: $f}}' |
    PATH="$narrow" FAKE_LOG="$WORK/log" FAKE_FAIL="$fail" CLAUDE_PROJECT_DIR="$project" "$BASH_ABS" "$HOOK"
}

# 記録に指定の呼び出しがあるか
called() {
  grep -qF -- "$1" "$WORK/log"
}

# 記録に指定の呼び出しが無いか
not_called() {
  ! grep -qF -- "$1" "$WORK/log"
}

# 知らせの文に指定の文字列があるか（直前の run_hook の出力を $WORK/out から読む）
out_has() {
  jq -r '.hookSpecificOutput.additionalContext' "$WORK/out" | grep -qF -- "$1"
}

# 知らせが出ていないか
out_empty() {
  [ ! -s "$WORK/out" ]
}

# 知らせの文に指定の文字列が無いか
out_lacks() {
  ! grep -qF -- "$1" < <(jq -r '.hookSpecificOutput.additionalContext' "$WORK/out")
}

# 知らせの文で、$1 が $2 より前の行に出るか
out_before() {
  local a b
  a=$(jq -r '.hookSpecificOutput.additionalContext' "$WORK/out" | grep -nF -- "$1" | head -n 1 | cut -d: -f1)
  b=$(jq -r '.hookSpecificOutput.additionalContext' "$WORK/out" | grep -nF -- "$2" | head -n 1 | cut -d: -f1)
  [ -n "$a" ] && [ -n "$b" ] && [ "$a" -lt "$b" ]
}

OX=$(make_app '{"lint":"oxlint","typecheck":"tsc -b --noEmit"}')
run_hook "$OX" "$OX/frontend/src/App.tsx" > "$WORK/out"
check "oxlint のアプリでは oxlint を呼ぶ" called "npx --no-install oxlint $OX/frontend/src/App.tsx"
check "oxlint のアプリでは eslint を呼ばない" not_called "eslint"
check "typecheck スクリプトを呼ぶ" called "npm run --silent typecheck"
check "どれも通れば知らせない" out_empty

ES=$(make_app '{"lint":"eslint .","typecheck":"tsc -b --noEmit"}')
run_hook "$ES" "$ES/frontend/src/main.ts" > "$WORK/out"
check "eslint のアプリでは eslint を 1 ファイルに呼ぶ" called "npx --no-install eslint $ES/frontend/src/main.ts"
check "eslint のアプリでは oxlint を呼ばない" not_called "oxlint"

TSE=$(make_app '{"lint":"node check-typescript-eslint-rules.mjs","typecheck":"tsc"}')
run_hook "$TSE" "$TSE/frontend/src/a.ts" > "$WORK/out"
check "名前の一部に eslint を含むだけなら呼ばない" not_called "eslint"

BOTH=$(make_app '{"lint":"oxlint && eslint src","typecheck":"tsc"}')
run_hook "$BOTH" "$BOTH/frontend/src/a.ts" > "$WORK/out"
check "両方書いてあれば oxlint を呼ぶ" called "npx --no-install oxlint"
check "両方書いてあれば eslint も呼ぶ" called "npx --no-install eslint"

OTHER=$(make_app '{"lint":"biome lint","typecheck":"tsc"}')
run_hook "$OTHER" "$OTHER/frontend/src/a.ts" > "$WORK/out"
check "oxlint・eslint 以外の lint なら lint を呼ばない" bash -c "! grep -q 'oxlint\|eslint' '$WORK/log'"
check "oxlint・eslint 以外の lint なら知らせない" out_empty

NOLINT=$(make_app '{}')
run_hook "$NOLINT" "$NOLINT/frontend/src/a.ts" > "$WORK/out"
check "lint スクリプトが無ければ lint を呼ばない" bash -c "! grep -q 'oxlint\|eslint' '$WORK/log'"
check "typecheck スクリプトが無ければ tsc を直接呼ぶ" called "npx --no-install tsc --noEmit"

run_hook "$OX" "$OX/frontend/src/App.tsx" "oxlint" > "$WORK/out"
check "oxlint が失敗したら知らせる" out_has "[oxlint 失敗]"
check "知らせに lint の出力を入れる" out_has "偽の oxlint のエラー"
check "frontend/ のアプリでも知らせから色付けの制御文字を外す" bash -c "! jq -r '.hookSpecificOutput.additionalContext' '$WORK/out' | grep -q \$'\\x1b'"

run_hook "$OX" "$OX/frontend/src/App.tsx" "typecheck" > "$WORK/out"
check "typecheck が失敗したら知らせる" out_has "[typecheck 失敗]"

run_hook "$OX" "$OX/frontend/src/index.css" > "$WORK/out"
check "CSS では何も呼ばない" bash -c "[ ! -s '$WORK/log' ]"

run_hook "$OX" "$WORK/elsewhere/a.ts" > "$WORK/out"
check "frontend の外の .ts では何も呼ばない" bash -c "[ ! -s '$WORK/log' ]"

BARE="$WORK/bare"
mkdir -p "$BARE/frontend/src"
run_hook "$BARE" "$BARE/frontend/src/a.ts" > "$WORK/out"
check "package.json が無ければ何も呼ばない" bash -c "[ ! -s '$WORK/log' ]"
jq -n '{scripts: {typecheck: "tsc", lint: "oxlint"}}' > "$BARE/package.json"
run_hook "$BARE" "$BARE/src/a.ts" > "$WORK/out"
check "frontend/ があれば、直下に package.json（typecheck・lint 付き）があっても直下は見ない" bash -c "[ ! -s '$WORK/log' ]"

# サイトがリポジトリ直下にあるアプリ（portfolio の形：frontend/ が無く、直下に package.json）
make_root_site() {
  local dir="$WORK/site-$RANDOM"
  mkdir -p "$dir/src/pages" "$dir/node_modules"
  jq -n --argjson s "$1" '{scripts: $s}' > "$dir/package.json"
  echo "$dir"
}
SITE=$(make_root_site '{"typecheck":"astro check","lint":"node scripts/check-public-profile.mjs"}')
run_hook "$SITE" "$SITE/src/pages/index.astro" > "$WORK/out"
check "直下のサイトで .astro を変えたら typecheck を呼ぶ" called "npm run --silent typecheck"
check "直下のサイトで lint が oxlint・eslint でなければ lint を呼ばない" bash -c "! grep -q 'oxlint\|eslint' '$WORK/log'"
check "直下のサイトで通れば知らせない" out_empty
run_hook "$SITE" "$SITE/src/lib/a.ts" "typecheck" > "$WORK/out"
check "直下のサイトで .ts の typecheck が失敗したら知らせる" out_has "[typecheck 失敗]"
check "知らせから色付けの制御文字を外す" bash -c "! jq -r '.hookSpecificOutput.additionalContext' '$WORK/out' | grep -q \$'\\x1b'"
run_hook "$SITE" "$SITE/.astro/types.d.ts" > "$WORK/out"
check "直下のサイトでも Astro が作る型（.astro/）は見ない" bash -c "[ ! -s '$WORK/log' ]"
run_hook "$SITE" "$SITE/node_modules/x/index.d.ts" > "$WORK/out"
check "直下のサイトでも依存（node_modules）は見ない" bash -c "[ ! -s '$WORK/log' ]"
run_hook "$SITE" "$SITE/dist/_astro/a.ts" > "$WORK/out"
check "直下のサイトでもビルドの成果物（dist）は見ない" bash -c "[ ! -s '$WORK/log' ]"
TOOLS=$(make_root_site '{"format":"prettier --write ."}')
run_hook "$TOOLS" "$TOOLS/src/a.ts" > "$WORK/out"
check "直下の package.json に typecheck が無ければ tsc を呼ばない" bash -c "[ ! -s '$WORK/log' ]"

# Windows の書き方の場所（Windows の Claude Code は C:\Users\…\x.tsx の形で渡す。2026-11-18 にこれで検査が黙って外れていた）。
# cygpath がある所（Windows の Git Bash）でだけ流す（Linux には cygpath が無く、C:\… の形は来ないため）
if command -v cygpath >/dev/null 2>&1; then
  WIN=$(make_app '{"lint":"oxlint","typecheck":"tsc -b --noEmit"}')
  run_hook "$WIN" "$(cygpath -w "$WIN/frontend/src/App.tsx")" > "$WORK/out"
  check "Windows の書き方（C:\\…）のファイルでも typecheck を呼ぶ" called "npm run --silent typecheck"
  check "Windows の書き方のファイルには、/ の形に直した場所で lint を当てる" called "npx --no-install oxlint $(cygpath -u "$WIN/frontend/src/App.tsx")"
  run_hook "$(cygpath -w "$WIN")" "$(cygpath -w "$WIN/frontend/src/App.tsx")" > "$WORK/out"
  check "プロジェクトの場所も C:\\… の形で来たら typecheck を呼ぶ" called "npm run --silent typecheck"
  run_hook "$(cygpath -m "$WIN")" "$(cygpath -m "$WIN/frontend/src/App.tsx")" > "$WORK/out"
  check "C:/… の形（/ 区切り）でも typecheck を呼ぶ" called "npm run --silent typecheck"
  run_hook "$(cygpath -w "$WIN")" "$(cygpath -w "$WIN/frontend/src/App.tsx")" "typecheck" > "$WORK/out"
  check "Windows の書き方でも typecheck が失敗したら知らせる" out_has "[typecheck 失敗]"
  run_hook "$WIN" "$(cygpath -w "$WORK/elsewhere/a.ts")" > "$WORK/out"
  check "Windows の書き方でもプロジェクトの外の .ts では何も呼ばない" bash -c "[ ! -s '$WORK/log' ]"
  run_hook "$(cygpath -w "$WIN")" "$(cygpath -w "$WIN/frontend/src/index.css")" > "$WORK/out"
  check "Windows の書き方でも CSS では何も呼ばない" bash -c "[ ! -s '$WORK/log' ]"
fi

# 同じリポジトリの別の作業フォルダ（git worktree）
G=(git -c user.name=test -c user.email=test@example.com -c init.defaultBranch=main -c commit.gpgsign=false -c core.hooksPath=/dev/null)
REPO=$(make_app '{"lint":"oxlint","typecheck":"tsc -b --noEmit"}')
OTHER=$(make_app '{"lint":"oxlint","typecheck":"tsc -b --noEmit"}')
: > "$REPO/frontend/src/a.ts"
: > "$OTHER/frontend/src/a.ts"
"${G[@]}" -C "$REPO" init -q && "${G[@]}" -C "$REPO" add -A && "${G[@]}" -C "$REPO" commit -q -m init
"${G[@]}" -C "$OTHER" init -q && "${G[@]}" -C "$OTHER" add -A && "${G[@]}" -C "$OTHER" commit -q -m init
"${G[@]}" -C "$REPO" worktree add -q "$WORK/wt-deps" -b with-deps
"${G[@]}" -C "$REPO" worktree add -q "$WORK/wt-nodeps" -b no-deps
mkdir -p "$WORK/wt-deps/frontend/node_modules"

run_hook "$REPO" "$WORK/wt-deps/frontend/src/a.ts" > "$WORK/out"
check "別の作業フォルダ（依存あり）でも typecheck を呼ぶ" called "npm run --silent typecheck"
check "別の作業フォルダでは、その作業フォルダのファイルに lint を当てる" called "npx --no-install oxlint $WORK/wt-deps/frontend/src/a.ts"
run_hook "$REPO" "$WORK/wt-deps/frontend/src/a.ts" "typecheck" > "$WORK/out"
check "別の作業フォルダで typecheck が失敗したら知らせる" out_has "[typecheck 失敗]"
run_hook "$REPO" "$WORK/wt-nodeps/frontend/src/a.ts" > "$WORK/out"
check "別の作業フォルダに node_modules が無ければ何も呼ばない" bash -c "[ ! -s '$WORK/log' ]"
check "別の作業フォルダに node_modules が無ければ知らせない" out_empty
run_hook "$REPO" "$OTHER/frontend/src/a.ts" > "$WORK/out"
check "別のリポジトリのファイルでは何も呼ばない" bash -c "[ ! -s '$WORK/log' ]"
run_hook "$REPO" "$REPO/frontend/src/a.ts" > "$WORK/out"
check "本体（git の中）のファイルは今までどおり typecheck を呼ぶ" called "npm run --silent typecheck"
if command -v cygpath >/dev/null 2>&1; then
  run_hook "$(cygpath -w "$REPO")" "$(cygpath -w "$WORK/wt-deps/frontend/src/a.ts")" > "$WORK/out"
  check "Windows の書き方でも、別の作業フォルダ（依存あり）で typecheck を呼ぶ" called "npm run --silent typecheck"
  run_hook "$(cygpath -w "$REPO")" "$(cygpath -w "$OTHER/frontend/src/a.ts")" > "$WORK/out"
  check "Windows の書き方でも、別のリポジトリのファイルでは何も呼ばない" bash -c "[ ! -s '$WORK/log' ]"
fi

# 対象の外の種類（文書など）では、場所の変換や git の照会をせずに終える。記録だけする偽の git を PATH の先頭に置いて数える
mkdir -p "$WORK/gitspy"
REAL_GIT="$(command -v git)"
printf '#!%s\necho "git $*" >> "%s"\nexec "%s" "$@"\n' "$BASH_ABS" "$WORK/gitlog" "$REAL_GIT" > "$WORK/gitspy/git"
chmod +x "$WORK/gitspy/git"
run_git_spy() {
  : > "$WORK/gitlog"
  jq -n --arg f "$2" '{tool_input: {file_path: $f}}' |
    PATH="$WORK/gitspy:$WORK/bin:$PATH" FAKE_LOG="$WORK/log" CLAUDE_PROJECT_DIR="$1" bash "$HOOK" > /dev/null
}
: > "$REPO/README.md"
run_git_spy "$REPO" "$REPO/README.md"
check "文書（.md）の編集では git を 1 回も呼ばない" test ! -s "$WORK/gitlog"
run_git_spy "$REPO" "$REPO/frontend/src/a.ts"
check "対象の種類（.ts）では今までどおり git で場所を調べる（偽の git の確かめ）" test -s "$WORK/gitlog"
run_hook "$OX" "$OX/frontend/src/App.TSX" > "$WORK/out"
check "大文字の拡張子（.TSX）は今と同じく対象にしない" bash -c "[ ! -s '$WORK/log' ]"

# 型の検査と lint を同時に走らせる（型の検査は lint が終わった印を待つ。順に走らせると 5 秒待って「同時」が記録されない）
SYNC="$WORK/sync"
mkdir -p "$SYNC"
: > "$WORK/log"
jq -n --arg f "$OX/frontend/src/App.tsx" '{tool_input: {file_path: $f}}' |
  PATH="$WORK/bin:$PATH" FAKE_LOG="$WORK/log" FAKE_SYNC="$SYNC" CLAUDE_PROJECT_DIR="$OX" bash "$HOOK" > "$WORK/out"
check "型の検査と lint を同時に走らせる" called "同時"
check "同時に走らせても、どれも通れば知らせない" out_empty
run_hook "$OX" "$OX/frontend/src/App.tsx" "typecheck oxlint" > "$WORK/out"
check "型と lint の両方が失敗したら、両方を知らせる（型）" out_has "[typecheck 失敗]"
check "型と lint の両方が失敗したら、両方を知らせる（lint）" out_has "[oxlint 失敗]"
check "知らせは型 → lint の順" out_before "[typecheck 失敗]" "[oxlint 失敗]"
check "誤りの知らせの文は今までと同じ" out_has "編集後の自動チェックでエラーが出ました。続行前に修正してください。"

# 道具が見つからないときは「未検査」と知らせ、「続行前に修正してください」を付けない
NONPM=$(make_narrow_path narrow-nonpm npx)
run_hook_narrow "$NONPM" "$OX" "$OX/frontend/src/App.tsx" > "$WORK/out"
check "npm が無ければ「[未検査] npm が見つからない」と知らせる" out_has "[未検査] npm が見つからない"
check "npm が無いだけなら「続行前に修正してください」を付けない" out_lacks "続行前に修正してください"
check "npm が無くても lint は回す" called "npx --no-install oxlint"
NOTOOLS=$(make_narrow_path narrow-none)
run_hook_narrow "$NOTOOLS" "$NOLINT" "$NOLINT/frontend/src/a.ts" > "$WORK/out"
check "npx が無ければ「[未検査] npx が見つからない」と知らせる" out_has "[未検査] npx が見つからない"
check "npx が無いだけなら「続行前に修正してください」を付けない" out_lacks "続行前に修正してください"
run_hook "$OX" "$OX/frontend/src/App.tsx" "" "oxlint" > "$WORK/out"
check "npx --no-install で lint の道具が入っていなければ「[未検査] oxlint が見つからない」" out_has "[未検査] oxlint が見つからない"
check "lint の道具が入っていないだけなら「続行前に修正してください」を付けない" out_lacks "続行前に修正してください"
run_hook "$NOLINT" "$NOLINT/frontend/src/a.ts" "" "tsc" > "$WORK/out"
check "npx --no-install で tsc が入っていなければ「[未検査] tsc が見つからない」" out_has "[未検査] tsc が見つからない"
check "tsc が入っていないだけなら「[tsc --noEmit 失敗]」にしない" out_lacks "[tsc --noEmit 失敗]"
run_hook "$OX" "$OX/frontend/src/App.tsx" "typecheck" "oxlint" > "$WORK/out"
check "誤りと未検査が両方あれば、誤りを知らせる" out_has "[typecheck 失敗]"
check "誤りと未検査が両方あれば、誤りに「続行前に修正してください」を付ける" out_has "続行前に修正してください"
check "誤りと未検査が両方あれば、未検査も分けて知らせる" out_has "[未検査] oxlint が見つからない"
check "誤りと未検査が両方あれば、誤り → 未検査の順" out_before "[typecheck 失敗]" "[未検査] oxlint が見つからない"

# npm run 経由の型の検査は、依存が入っていないと必ず失敗する。コードの誤りと取り違えない
NODEPS=$(make_app '{"typecheck":"tsc -b --noEmit"}')
rmdir "$NODEPS/frontend/node_modules"
run_hook "$NODEPS" "$NODEPS/frontend/src/a.ts" "typecheck" > "$WORK/out"
check "node_modules が無くて typecheck が失敗したら「[未検査] node_modules が無い」" out_has "[未検査] node_modules が無い"
check "node_modules が無いだけなら「続行前に修正してください」を付けない" out_lacks "続行前に修正してください"

# Go：go が無ければ未検査、go vet が失敗したら誤り
GOAPP="$WORK/goapp"
mkdir -p "$GOAPP/backend"
: > "$GOAPP/backend/go.mod"
run_hook_narrow "$NOTOOLS" "$GOAPP" "$GOAPP/backend/main.go" > "$WORK/out"
check "go が無ければ「[未検査] go が見つからない」と知らせる" out_has "[未検査] go が見つからない"
check "go が無いだけなら「続行前に修正してください」を付けない" out_lacks "続行前に修正してください"
run_hook "$GOAPP" "$GOAPP/backend/main.go" "vet" > "$WORK/out"
check "go vet が失敗したら知らせる" out_has "[go vet 失敗]"
run_hook "$GOAPP" "$GOAPP/backend/main.go" > "$WORK/out"
check "go vet が通れば知らせない" out_empty

echo
if [ "$failures" -gt 0 ]; then
  echo "NG が $failures 件"
  exit 1
fi
echo "すべて ok"
