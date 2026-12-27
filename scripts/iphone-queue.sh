#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."

queue=refs/iphone-ready
repo="$PWD"

fail() { echo "✖ $*" >&2; exit 1; }

case "${1:-}" in
  ready)
    branch="$(git branch --show-current)"
    [ -n "$branch" ] && [ "$branch" != main ] || fail "запусти из ветки с готовыми правками"
    [ -z "$(git status --porcelain)" ] || fail "сначала закоммить правки в $branch"
    commit="$(git rev-parse HEAD)"
    git update-ref "$queue/$branch" "$commit"
    echo "✔ $branch (${commit:0:7}) в очереди на установку"
    exit 0
    ;;
  integrate) ;;
  *) fail "использование: scripts/iphone-queue.sh ready" ;;
esac

[ "$(git branch --show-current)" = main ] || fail "для установки открой основной клон на main"
[ -z "$(git status --porcelain)" ] || fail "в main есть незакоммиченные правки"
git fetch --quiet origin
git merge-base --is-ancestor main origin/main ||
  fail "в локальном main есть коммиты, которых нет на GitHub"
git merge --ff-only --quiet origin/main
base="$(git rev-parse HEAD)"

workspace=""
integration_branch=""
cleanup() {
  if [ -n "$workspace" ]; then
    if trash "$workspace"; then
      git worktree prune --expire now
      if [ -n "$integration_branch" ]; then
        git branch -D "$integration_branch" >/dev/null
      fi
    else
      echo "Временный worktree остался в $workspace" >&2
    fi
  fi
}
trap cleanup EXIT

refs="$(git for-each-ref --format='%(objectname) %(refname)' "$queue/")"
while read -r commit ref; do
  [ -n "$ref" ] || continue
  branch="${ref#"$queue/"}"
  git merge-base --is-ancestor "$commit" "$base" && continue

  if [ -z "$workspace" ]; then
    worktrees="$HOME/.codex/worktrees"
    mkdir -p "$worktrees"
    workspace="$(mktemp -d "$worktrees/iphone-install.XXXXXXXX")"
    checkout="$workspace/super-pooper-app"
    ln -s "$repo/../list-lab" "$workspace/list-lab"
    temporary_branch="codex/${workspace##*/}"
    git worktree add --quiet -b "$temporary_branch" "$checkout" "$base"
    integration_branch="$temporary_branch"
  fi

  if git -C "$checkout" merge-base --is-ancestor "$commit" HEAD; then
    continue
  fi
  echo "▶ Добавляю $branch (${commit:0:7})"
  previous="$(git -C "$checkout" rev-parse HEAD)"
  git -C "$checkout" merge --no-edit "$commit" ||
    fail "конфликт при вливании $branch. Обнови ветку, разреши конфликт и пометь её заново"
  git -C "$checkout" diff --check "$previous"..HEAD ||
    fail "git diff --check не прошёл для $branch"
done <<< "$refs"

if [ -n "$integration_branch" ]; then
  echo "▶ Собираю приложение и компилирую тесты для всей очереди"
  (
    cd "$checkout"
    xcodebuild -project SuperPooper.xcodeproj -scheme SuperPooper \
      -destination 'generic/platform=iOS' -derivedDataPath .build/iphone-queue \
      CODE_SIGNING_ALLOWED=NO build-for-testing -quiet
  ) || fail "сборка и компиляция тестов не прошли для итоговой очереди"
  git pull --ff-only --quiet origin main
  [ "$(git rev-parse HEAD)" = "$base" ] ||
    fail "main обновился во время проверок. Запусти установку ещё раз"
  [ -z "$(git status --porcelain)" ] || fail "в main появились незакоммиченные правки"
  git merge --ff-only "$integration_branch" &&
    git push origin main || fail "не удалось отправить main на GitHub. Проверь вывод Git перед повторным запуском"
fi

while read -r commit ref; do
  [ -n "$ref" ] || continue
  git update-ref -d "$ref" "$commit" 2>/dev/null || true
done <<< "$refs"

unmerged="$(git for-each-ref --no-merged main --format='%(refname:short)' refs/heads/)"
if [ -n "$unmerged" ]; then
  printf 'Ветки вне очереди:\n%s\n' "$unmerged"
fi
