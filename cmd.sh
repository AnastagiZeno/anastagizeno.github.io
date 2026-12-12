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

# Bash 脚本读不到交互式 zsh 中的别名，macOS 可直接按应用名打开。
function try_editor() {
    local cli="$1" app="$2" file="$3"
    if has "$cli" && "$cli" "$file" 2>/dev/null; then
        return 0
    fi
    [[ "$OSTYPE" == darwin* ]] && open -a "$app" "$file" 2>/dev/null
}

function open_post() {
    local file="$PWD/$1"
    if try_editor zed Zed "$file"; then
        printf '已用 Zed 打开 %s\n' "$1"
    elif try_editor subl "Sublime Text" "$file"; then
        printf 'Zed 不可用，已用 Sublime Text 打开 %s\n' "$1"
    else
        printf '文章已创建，请手动打开 %s\n' "$file" >&2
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
        open_post "$rel"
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
    local bold='' cyan='' green='' yellow='' reset=''
    if [[ -t 1 && "${TERM:-}" != dumb && -z "${NO_COLOR:-}" ]]; then
        bold=$'\033[1m'
        cyan=$'\033[1;36m'
        green=$'\033[32m'
        yellow=$'\033[33m'
        reset=$'\033[0m'
    fi

    cat <<EOF

  ${cyan}blog${reset}  ·  shahrazad.fun

  ${bold}写文章${reset}
    ${green}blog -n "my post"${reset}    新建 my post.md
    ${green}blog -n${reset}              用今天的日期命名，如 $(date +%Y%m%d).md

    目录  content/archive/     编辑器  Zed → Sublime Text（备用）

  ${bold}本地构建${reset}
    ${green}blog -d${reset}              生成静态文件到 public/，不推送

  ${bold}发布到阿里云${reset}
    ${yellow}blog -x${reset}              重新构建并发布（常用）
    ${yellow}blog -l${reset}              直接发布现有 public/，跳过构建

    ${yellow}注意${reset}  -x 和 -l 都会把源码推送到公开仓库，包括草稿。

  ${cyan}blog -h${reset}  或  ${cyan}blog --help${reset}  查看帮助

EOF
}

# -------- entry --------
if [[ $# -eq 0 || "$1" == --help ]]; then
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
