#!/usr/bin/env bash
# PostToolUse(Edit|Write) — 編集した直後に、その言語のチェックを回す
#
# frontend/ の .ts・.tsx・.astro を触ったら typecheck と lint（package.json の lint スクリプトに書かれた oxlint・eslint。両方あれば両方）、backend/*.go を触ったら go vet。
# frontend/ が無く、リポジトリ直下に package.json があるアプリ（portfolio）は、直下を frontend/ の代わりに見る。
# lint スクリプトのオプション（--deny-warnings など）は引き継がない。名前だけを見て、編集した 1 ファイルに当てる。
# 対象のディレクトリがまだ無い間（プロジェクト初期化より前）は何もしない。
# 同じリポジトリの別の作業フォルダ（git worktree）での編集も、その作業フォルダの中で検査する（別のセッションと重ならないよう
# worktree で直したとき、検査が回っていなかった。2026-10-11）。ただし画面側は、その作業フォルダに node_modules が無ければ回さない
# （依存が入っていないと型チェックが必ず失敗し、編集のたびに同じ失敗を知らせてしまうため。npm ci すれば回る）。
# 対象の種類（.ts・.tsx・.astro・.go）でなければ、場所の変換や git を呼ぶ前に終える（文書の編集のたびに git を起こさないため。2026-12-16）。
# 型の検査と lint は同時に走らせ、両方の終わりを待ってから、型 → lint の順で知らせる（片方の失敗がもう片方の結果を消さない）。
# 道具（npm・npx・go、npx --no-install で呼ぶ tsc・oxlint・eslint）が見つからないときは「[未検査] … が見つからない」と知らせ、
# コードの誤り（「続行前に修正してください」）とは分けて出す。黙って通さない。
#
# 結果は hookSpecificOutput.additionalContext で返し、意図的にブロックはしない。
# 複数ファイルにまたがるリファクタの途中で型エラーが出るのは正常なため。
# 強制的に直させたい場合は decision:"block" に変える。
#
# 入力：標準入力に PostToolUse イベントの JSON（.tool_input.file_path に編集したファイル）
# 出力：問題があれば JSON を stdout に出して exit 0
set -uo pipefail

# 編集したファイルが、同じリポジトリの別の作業フォルダ（git worktree）か、プロジェクトの中にあれば、
# ROOT（その作業フォルダかプロジェクトの一番上）・REL（そこからの相対パス）・WORKTREE（別の作業フォルダなら 1）を決めて成功を返す。
# どちらでもなければ失敗を返す。look-notice.sh にも同じ関数がある（直すときは両方）
locate_in_repo() {
  local file="$1" project="$2" dir mine theirs top ptop prefix
  WORKTREE=0
  dir=$(dirname "$file")
  if [ -d "$dir" ] \
    && mine=$(git -C "$dir" rev-parse --path-format=absolute --git-common-dir 2>/dev/null) \
    && theirs=$(git -C "$project" rev-parse --path-format=absolute --git-common-dir 2>/dev/null) \
    && [ "$mine" = "$theirs" ] \
    && top=$(git -C "$dir" rev-parse --show-toplevel 2>/dev/null) \
    && ptop=$(git -C "$project" rev-parse --show-toplevel 2>/dev/null) \
    && [ "$top" != "$ptop" ] \
    && prefix=$(git -C "$dir" rev-parse --show-prefix 2>/dev/null); then
    ROOT="$top"
    REL="${prefix}$(basename "$file")"
    WORKTREE=1
    return 0
  fi
  case "$file" in
    "$project"/*) ROOT="$project"; REL=${file#"$project"/}; return 0 ;;
  esac
  return 1
}

# npx --no-install で呼んだ道具が入っていないときの npm の文か（npm 7 以降の 2 通りの書き方）
missing_tool() {
  case "$1" in
    *"canceled due to missing packages"*|*"could not determine executable to run"*) return 0 ;;
  esac
  return 1
}

INPUT=$(cat)
FILE=$(printf '%s' "$INPUT" | jq -r '.tool_input.file_path // empty' 2>/dev/null)
[ -n "$FILE" ] || exit 0

# 下の case が扱う種類でなければ、場所の変換や git の照会をせずに終える（大文字小文字は下の case と同じく区別する）
case "$FILE" in
  *.ts|*.tsx|*.astro|*.go) ;;
  *) exit 0 ;;
esac

# Windows の場所の書き方（C:\…）をそろえる関数 normalize_path（look-notice.sh と共通）
# shellcheck source=/dev/null
. "$(dirname "${BASH_SOURCE[0]}")/lib-path.sh" || { echo "check-edited: lib-path.sh を読めません" >&2; exit 0; }

# Windows では C:\… と /c/… のどちらで来ても比べられるよう、ファイルとプロジェクトの場所を同じ形にそろえる（Linux では何もしない）
FILE=$(normalize_path "$FILE")
PROJECT_DIR=$(normalize_path "${CLAUDE_PROJECT_DIR:-$(pwd)}")
locate_in_repo "$FILE" "$PROJECT_DIR" || exit 0
# 別の作業フォルダなら、そこをプロジェクトとみなして検査する（パスの書き方を揃え、下の case で当てられるようにする）
if [ "$WORKTREE" -eq 1 ]; then
  # Windows の git は作業フォルダの場所を C:/… の形で返すので、上と同じ形にそろえる（Linux では何もしない）
  ROOT=$(normalize_path "$ROOT")
  PROJECT_DIR="$ROOT"
  FILE="$ROOT/$REL"
fi
BACKEND="$PROJECT_DIR/backend"

# 画面側（Node のプロジェクト）の場所。frontend/ があればそこ。
# frontend/ が無く、リポジトリ直下に package.json があるときだけ直下をサイトの場所とみなす
# （portfolio はサイトがリポジトリ直下にあり、以前はこのフックが何も回していなかった。2026-10-11 に直した）
if [ ! -d "$PROJECT_DIR/frontend" ] && [ -f "$PROJECT_DIR/package.json" ]; then
  FRONTEND="$PROJECT_DIR"
  ROOT_SITE=1
else
  FRONTEND="$PROJECT_DIR/frontend"
  ROOT_SITE=0
fi

# REPORT はコードの誤り（型 → lint の順）、UNCHECKED は道具が無くて回せなかった検査
REPORT=""
UNCHECKED=""

case "$FILE" in
  # 依存・ビルドの成果物・Astro が作る型の置き場は見ない（直下がサイトのときに拾わないため）
  "$FRONTEND"/node_modules/*|"$FRONTEND"/dist/*|"$FRONTEND"/.astro/*)
    exit 0
    ;;

  "$FRONTEND"/*.ts|"$FRONTEND"/*.tsx|"$FRONTEND"/*.astro)
    [ -f "$FRONTEND/package.json" ] || exit 0
    # 別の作業フォルダで依存が入っていなければ回さない（上の説明）
    if [ "$WORKTREE" -eq 1 ] && [ ! -d "$FRONTEND/node_modules" ]; then
      exit 0
    fi

    # 型チェック：typecheck スクリプトがあればそれを、無ければ tsc を直接叩く。
    # 直下がサイトのときは typecheck スクリプトがある場合だけ（道具のためだけの package.json で tsc を呼んで失敗を出さないため）
    TYPE_CMD=()
    TYPE_LABEL=""
    TYPE_REPORT=""
    TYPE_UNCHECKED=""
    if jq -e '.scripts.typecheck' "$FRONTEND/package.json" >/dev/null 2>&1; then
      if command -v npm >/dev/null 2>&1; then
        TYPE_CMD=(npm run --silent typecheck)
        TYPE_LABEL="[typecheck 失敗]"
      else
        TYPE_UNCHECKED="[未検査] npm が見つからない（typecheck を回せない）"$'\n'
      fi
    elif [ "$ROOT_SITE" -eq 0 ]; then
      if command -v npx >/dev/null 2>&1; then
        TYPE_CMD=(npx --no-install tsc --noEmit)
        TYPE_LABEL="[tsc --noEmit 失敗]"
      else
        TYPE_UNCHECKED="[未検査] npx が見つからない（tsc を回せない）"$'\n'
      fi
    fi

    # 型チェックは裏で走らせ、その間に lint を回す。出力は一時ファイルに受ける。
    # 一時の置き場を作れなければ、同時には走らせず先に済ませる
    TYPE_PID=""
    TYPE_OUT=""
    TYPE_STATUS=0
    if [ "${#TYPE_CMD[@]}" -gt 0 ]; then
      if TMP_DIR=$(mktemp -d "${TMPDIR:-/tmp}/check-edited.XXXXXX" 2>/dev/null); then
        trap 'rm -rf "$TMP_DIR"' EXIT
        (cd "$FRONTEND" && "${TYPE_CMD[@]}") > "$TMP_DIR/type.out" 2>&1 &
        TYPE_PID=$!
      else
        TYPE_OUT=$(cd "$FRONTEND" && "${TYPE_CMD[@]}" 2>&1)
        TYPE_STATUS=$?
      fi
    fi

    # lint：編集した1ファイルだけを対象にする（全体を回すと編集のたびに遅くなる）。
    # どの lint を呼ぶかは package.json の lint スクリプトに書かれた名前で決める。oxlint・eslint のどちらも無ければ呼ばない
    # （以前は lint スクリプトがあれば eslint を決め打ちで呼び、oxlint のアプリで毎回「eslint 失敗」を出していた。2026-10-11 に直した）
    LINT_REPORT=""
    LINT_UNCHECKED=""
    LINT_SCRIPT=$(jq -r '.scripts.lint // empty' "$FRONTEND/package.json" 2>/dev/null)
    for LINTER in oxlint eslint; do
      # 前後が英数字・_・- でない所だけを名前とみなす（typescript-eslint などの一部を拾わないため）
      if printf '%s' "$LINT_SCRIPT" | grep -qE "(^|[^[:alnum:]_-])${LINTER}([^[:alnum:]_-]|\$)"; then
        if ! command -v npx >/dev/null 2>&1; then
          LINT_UNCHECKED="${LINT_UNCHECKED}[未検査] npx が見つからない（${LINTER} を回せない）"$'\n'
          continue
        fi
        if ! OUT=$(cd "$FRONTEND" && npx --no-install "$LINTER" "$FILE" 2>&1); then
          if missing_tool "$OUT"; then
            LINT_UNCHECKED="${LINT_UNCHECKED}[未検査] ${LINTER} が見つからない（npx --no-install。npm ci で入る）"$'\n'
          else
            LINT_REPORT="${LINT_REPORT}[${LINTER} 失敗] $FILE"$'\n'"$OUT"$'\n'
          fi
        fi
      fi
    done

    # 型チェックの終わりを待ってから、型 → lint の順に並べる
    if [ -n "$TYPE_PID" ]; then
      wait "$TYPE_PID"
      TYPE_STATUS=$?
      TYPE_OUT=$(<"$TMP_DIR/type.out")
    fi
    if [ "$TYPE_STATUS" -ne 0 ]; then
      if [ "${TYPE_CMD[0]}" = npx ] && missing_tool "$TYPE_OUT"; then
        TYPE_UNCHECKED="[未検査] tsc が見つからない（npx --no-install。npm ci で入る）"$'\n'
      elif [ ! -d "$FRONTEND/node_modules" ]; then
        # npm run 経由だと「tsc が無い」の文がシェルと言語で変わるので、依存の置き場の有無で見分ける
        TYPE_UNCHECKED="[未検査] node_modules が無い（typecheck を回せない。npm ci で入る）"$'\n'
      else
        TYPE_REPORT="$TYPE_LABEL"$'\n'"$TYPE_OUT"$'\n'
      fi
    fi
    REPORT="${TYPE_REPORT}${LINT_REPORT}"
    UNCHECKED="${TYPE_UNCHECKED}${LINT_UNCHECKED}"
    ;;

  "$BACKEND"/*.go)
    [ -f "$BACKEND/go.mod" ] || exit 0

    if command -v go >/dev/null 2>&1; then
      OUT=$(cd "$BACKEND" && go vet ./... 2>&1) || \
        REPORT="${REPORT}[go vet 失敗]"$'\n'"$OUT"$'\n'
    else
      UNCHECKED="[未検査] go が見つからない（go vet を回せない）"$'\n'
    fi
    ;;

  *)
    exit 0
    ;;
esac

if [ -z "$REPORT" ] && [ -z "$UNCHECKED" ]; then
  exit 0
fi

CTX=""
if [ -n "$REPORT" ]; then
  # 色付けの制御文字（astro check はパイプの先でも色を付ける）を外し、長すぎる出力は context を圧迫するので先頭だけ返す
  REPORT=$(printf '%s' "$REPORT" | sed $'s/\x1b\\[[0-9;]*m//g' | head -c 4000)
  CTX="編集後の自動チェックでエラーが出ました。続行前に修正してください。"$'\n'"$REPORT"
fi
if [ -n "$UNCHECKED" ]; then
  # 未検査はコードの誤りと分けて、誤りの出力に切られないよう後ろに足す
  [ -z "$CTX" ] || CTX="$CTX"$'\n\n'
  CTX="${CTX}編集後の自動チェックのうち、道具が見つからず回せなかったものがあります（未検査。コードの誤りではありません）。"$'\n'"${UNCHECKED%$'\n'}"
fi

jq -n --arg ctx "$CTX" \
  '{hookSpecificOutput: {hookEventName: "PostToolUse", additionalContext: $ctx}}'
exit 0
