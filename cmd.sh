#!/usr/bin/env bash
set -euo pipefail

# 从任意目录调用 blog，构建和提交都固定在本脚本所在的博客工作区。
unset GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE GIT_COMMON_DIR
CDPATH= cd -P -- "$(dirname "${BASH_SOURCE[0]}")"

# -------- utils --------
function die() { echo "[ERR] $*" >&2; exit 1; }
function has() { command -v "$1" >/dev/null 2>&1; }

# 有改动时才提交。之前推送失败时，重跑也能补推。
function safe_git_commit_push() {
    local branch="$1" revision
    git status --short --branch
    git add -A
    if ! git diff --cached --quiet; then
        git commit -m "tick-tock"
    fi
    revision=$(git rev-parse --verify HEAD)
    if [[ "$revision" != "$(git rev-parse --verify "refs/remotes/origin/$branch")" ]]; then
        git push --no-follow-tags origin "$revision:refs/heads/$branch"
    fi
}

# 打开目标文件到 Sublime（优先 subl，没有则用 macOS open）
function open_in_sublime() {
    local file="$1"
    if has subl; then
        subl "$file"
    elif has open; then
        open -a "Sublime Text" "$file" || echo "[warn] 'open -a Sublime Text' 失败，请检查 Sublime 是否安装"
    else
        echo "[warn] 找不到 'subl' 或 'open'，已生成文件：$file"
    fi
}

# 等待文件出现（默认最多等 5 秒）
function wait_for_file() {
    local file="$1"
    local tries="${2:-10}"     # 10 次，每次 0.5s
    local interval="${3:-0.5}" # 间隔 0.5s
    for _ in $(seq 1 "$tries"); do
        [[ -f "$file" ]] && return 0
        sleep "$interval"
    done
    return 1
}

# -------- features --------
function new_post() {
    has hugo || die "未检测到 hugo，请先安装： https://gohugo.io/getting-started/installing/"

    local name="${1:-}"
    if [[ -z "$name" ]]; then
        name="$(date +%Y%m%d)"
    fi

    # 去掉可能重复的 .md 后缀
    name="${name%.md}"
    local rel="content/archive/${name}.md"

    # 生成
    echo "[hugo] create: $rel"
    hugo new "$rel"  # hugo 会输出最终路径

    # 最多等待 5 秒直到文件出现
    if wait_for_file "$rel" 10 0.5; then
        echo "[ok] file ready: $rel"
        open_in_sublime "$rel"
    else
        echo "[warn] 生成后未发现文件：$rel"
    fi
}

function deploy() {
    has hugo || die "未检测到 hugo，请先安装： https://gohugo.io/getting-started/installing/"
    echo "[hugo] building..."
    # 一次构建足够；如需三连可保留
    hugo --gc --cleanDestinationDir --minify -d public
    echo "[hugo] build done -> public/"
}

# 发布前同时检查两个仓库，避免误把 public 当成主仓库的一部分。
function check_target() {
    local dir="$1" name="$2" branch="$3"
    local expected
    expected=$(CDPATH= cd -P -- "$dir" && pwd -P) || die "找不到发布目录 $dir"
    [[ "$(git -C "$dir" rev-parse --show-toplevel)" == "$expected" ]] || die "$dir 不是独立的 Git 仓库"
    [[ "$(git -C "$dir" branch --show-current)" == "$branch" ]] || die "$name 请切回 $branch"
    case "$(git -C "$dir" remote get-url --push --all origin)" in
        "git@github.com:AnastagiZeno/$name.git"|"https://github.com/AnastagiZeno/$name.git") ;;
        *) die "$dir 的推送地址与 $name 不符" ;;
    esac
    [[ -z "$(git -C "$dir" ls-files --unmerged)" ]] || die "$dir 有未解决的冲突"
}

function launch() {
    check_target . anastagizeno.github.io master
    check_target public Shahrazad main
    if [[ "${1-}" == --build ]]; then
        deploy
    fi
    echo "[launch] 推送博客源码"
    safe_git_commit_push master
    echo "[launch] 推送静态站点"
    (cd public && safe_git_commit_push main)
    echo "[launch] done, bye"
}

function usage() {
    cat <<'EOF'
Usage: blog [-n [post-name]] [-d] [-l] [-x] [-h]  (也可用 ./cmd.sh)

Options:
  -n[post-name]  新建一篇文章到 content/archive/ 下，并自动用 Sublime 打开。
                  -n          -> 使用当天日期作为文件名 (YYYYMMDD.md)
                  -nname      -> 使用 name.md （也支持 -n name）
                  -n"My Post" -> 支持空格的名称
  -d             本地构建（hugo -> public/）
  -l             推送公开博客源码与 public/ 仓库
  -x             先构建再推送（等价于 -d 后接 -l）
  -h             查看帮助

Note:
  1) 若 'subl' 命令不可用，会尝试 'open -a "Sublime Text"'（适用于 macOS）。
  2) 有改动时提交，有未推送的提交时补推。
  3) 含空格的文件名请用引号，例如 blog -n "my post"。
EOF
}

# -------- entry --------
if [[ $# -eq 0 ]]; then
    usage; exit 0
fi

# Bash 的 getopts 不支持可选参数，裸 -n 传空值以使用当天日期。
args=()
while (( $# )); do
    args+=("$1")
    if [[ "$1" == -n && ( $# == 1 || "${2-}" == -* ) ]]; then
        args+=("")
    fi
    shift
done
set -- "${args[@]}"
while getopts ":n:ldxh" opt; do
    case "${opt}" in
        n) new_post "${OPTARG:-}";;
        d) deploy;;
        l) launch;;
        x) launch --build;;
        h) usage; exit 0;;
        \?) echo "Invalid option: -${OPTARG}" >&2; usage; exit 1;;
        :)  echo "Option -${OPTARG} requires an argument." >&2; usage; exit 1;;
    esac
done
shift $((OPTIND - 1))
