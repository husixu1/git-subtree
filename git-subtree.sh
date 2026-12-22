#!/bin/bash
# git-subtree.sh: split/join git repositories in subdirectories of this one
#
# Copyright (C) 2009 Avery Pennarun <apenwarr@gmail.com>
# Copyright (C) 2026 Hu Sixu <husixu1@hotmail.com>
#
# Read lines like the original does: `read` without -r, where a backslash
# escapes the next character. Functions without arguments assert that.
# shellcheck disable=SC2162,SC2119,SC2120
# shellcheck disable=SC2178 # arrays and strings behind namerefs

# exit status 126 unless git runs this script from its exec path
gst.__check_installation() {
    local ok=false basename="${0##*[/\\]}"
    # Accept an exec path that leads PATH, as git puts it there, or is the
    # same directory as the first of PATH
    [[ -z "$GIT_EXEC_PATH" || ! -f "$GIT_EXEC_PATH/git-sh-setup" ]] || {
        [[ "${PATH#"${GIT_EXEC_PATH}:"}" == "$PATH" ]] || ok=true
        [[ ! "$GIT_EXEC_PATH" -ef "${PATH%%:*}" ]] 2>/dev/null || ok=true
    }
    ! "$ok" || return 0
    echo 'It looks like either your git installation or your'
    echo 'git-subtree installation is broken.'
    echo
    echo 'Tips:'
    echo " - If \`git --exec-path\` does not print the correct path to"
    echo '   your git install directory, then set the GIT_EXEC_PATH'
    echo '   environment variable to the correct directory.'
    echo " - Make sure that your \`$basename\` file is either in your"
    echo "   PATH or in your git exec path (\`$(git --exec-path)\`)."
    echo " - You should run git-subtree as \`git ${basename#git-}\`,"
    echo "   not as \`$basename\`."
    exit 126
} >&2

# Log =========================================================================

gst.inf() { "$log_quiet" || printf '%s\n' "$*"; }
gst.wrn() { printf 'warning: %s\n' "$*" >&2; }
gst.err() { printf 'error: %s\n' "$*" >&2; }
gst.crt() { printf 'fatal: %s\n' "$*" >&2 && exit 1; }
gst.dbg() { ! "$log_debug" || printf '%*s%s\n' $((indent * 2)) '' "$*" >&2; }

# Stop if a command fails.
# $@: command
gst.__assert() { "$@" || gst.crt "assertion failed: $*"; }

# Show progress on stderr, unless --quiet is given. With --debug, add
# a prefix instead, so the progress stays apart from the debug lines.
# $@: message
gst.__progress() {
    ! "$log_quiet" || return 0
    "$log_debug" || {
        printf '%s\r' "$*" >&2
        return 0
    }
    printf 'progress: %s\n' "$*" >&2
}

# Stop for an option that the command doesn't take.
# $1: option
# $2: command
gst.__die_incompatible_opt() {
    gst.__assert test "$#" = 2
    gst.crt "the '$1' flag does not make sense with 'git subtree $2'."
}

# Main ========================================================================

# Let git's parser normalize the arguments, e.g. `-P x` to `--prefix=x`.
# It prints `set -- <arguments>`, or the usage and an `exit`, for eval.
# $1: name of the result array holding the normalized arguments
# ${@:2}: arguments of `git subtree`
gst.__normalize_args() {
    local -n __res_ref="$1"
    shift
    # Describe the usage and options for git rev-parse --parseopt
    local spec='' nl=$'\n'
    spec+="git subtree add   --prefix=<prefix> [-S[=<key-id>]] <commit>$nl"
    spec+="git subtree add   --prefix=<prefix> [-S[=<key-id>]]"
    spec+=" <repository> <ref>$nl"
    spec+="git subtree merge --prefix=<prefix> [-S[=<key-id>]] <commit>$nl"
    spec+="git subtree split --prefix=<prefix> [-S[=<key-id>]] [<commit>]$nl"
    spec+="git subtree pull  --prefix=<prefix> [-S[=<key-id>]]"
    spec+=" <repository> <ref>$nl"
    spec+="git subtree push  --prefix=<prefix> [-S[=<key-id>]]"
    spec+=" <repository> <refspec>$nl"
    spec+="git subtree unpack [--prefix=<prefix>] [--stdout] [<commit>...]$nl"
    spec+="git subtree seal [-S[=<key-id>]]$nl"
    spec+="git subtree drop-cache [--prefix=<prefix>]$nl"
    spec+="--$nl"
    spec+="h,help!       show the help$nl"
    spec+="q,quiet!      quiet$nl"
    spec+="d,debug!      show debug messages$nl"
    spec+="P,prefix=     the name of the subdir to split out$nl"
    spec+=" options for 'split' (also: 'push')$nl"
    spec+="allow-modified  split detached commits changed since the merge$nl"
    spec+="annotate=     add a prefix to commit message of new commits$nl"
    spec+="b,branch!=    create a new branch from the split subtree$nl"
    spec+="f,force       move --branch even where it doesn't fast-forward$nl"
    spec+="cache         use the cache of earlier splits (default)$nl"
    spec+="ignore-joins  ignore prior --rejoin commits$nl"
    spec+="onto=         try connecting new tree to an existing one$nl"
    spec+="rejoin        merge the new branch back into HEAD$nl"
    spec+=" options for 'add' and 'merge' (also: 'pull', 'split --rejoin',"
    spec+=" and 'push --rejoin')$nl"
    spec+="squash        merge subtree changes as a single commit$nl"
    spec+="detached      merge without a merge commit (default:"
    spec+=" subtree.detached)$nl"
    spec+="e,edit        edit the commit message (default: in a terminal,"
    spec+=" without -m)$nl"
    spec+="m,message!=   use the given message as the commit message for the"
    spec+=" merge commit$nl"
    spec+="S,gpg-sign?key-id   GPG-sign commits. The keyid argument is optional"
    spec+=" and defaults to the committer identity$nl"
    spec+=" options for 'unpack'$nl"
    spec+="stdout!       print the pack of a detached commit$nl"
    [[ $# -ne 0 ]] || set -- -h
    local set_args=''
    set_args="$(printf '%s\n' "$spec" |
        git rev-parse --parseopt --stuck-long -- "$@" || echo exit $?)"
    eval "$set_args"
    __res_ref=("$@")
}

# Check whether to edit messages without --[no-]edit or --message, by the rule
# of git merge: GIT_MERGE_AUTOEDIT, else whether a user is at a terminal.
gst.__edits_by_default() {
    [[ -v GIT_MERGE_AUTOEDIT ]] || {
        [[ -t 0 && -t 1 ]]
        return
    }
    [[ ! "${GIT_MERGE_AUTOEDIT,,}" =~ ^(no|off|false|0|)$ ]]
}

# Read the options and the command from the normalized arguments. Read the cmd
# and --rejoin first, which decide the options allowed, for clearer errs.
# $1: Name of the result dict holding the args: the command, and the number of
#   args up to and with it (count); the booleans quiet, debug, rejoin, force,
#   cache, ignore_joins, allow_modified, squash, detached, edit and stdout,
#   true or false; and prefix, branch, onto, annotate, message and gpg_sign
# ${@:2}: normalized arguments
gst.parse_args() {
    local -n __dic_ref="$1"
    shift
    local opt='' rejoin=false count=0
    for opt in "$@"; do
        case "$opt" in
        --rejoin) rejoin=true ;;
        --no-rejoin) rejoin=false ;;
        --) break ;;
        esac
        count=$((count + 1))
    done
    local command="${*:count+2:1}"
    local allow_split=false allow_addmerge=false allow_edit=false
    local allow_unpack=false
    # shellcheck disable=SC2034 # read by gst.__set_option
    case "$command" in
    add | merge | pull) allow_addmerge=true allow_edit=true ;;
    # With --rejoin, they also add or merge
    split | push) allow_split=true allow_addmerge="$rejoin" ;;
    unpack) allow_unpack=true ;;
    seal | drop-cache) ;;
    *) gst.crt "unknown command '$command'" ;;
    esac
    local detached=''
    detached=$(git config --type=bool --default=false subtree.detached) || exit
    # shellcheck disable=SC2154 # keys, not variables
    __dic_ref=([command]="$command" [count]=$((count + 2)) [rejoin]="$rejoin"
        [quiet]=false [debug]=false [force]=false [cache]=true
        [ignore_joins]=false [allow_modified]=false [squash]=false
        [detached]="$detached" [edit]=false [stdout]=false)

    # Set an option, if the command takes it, else stop. Only while parsing.
    # $1: commands that take it: split, addmerge, edit, unpack, or all
    # $2 (optional): key of the option
    # $3 (optional): its value
    gst.__set_option() {
        local allowed="allow_$1"
        [[ "$1" == all ]] || "${!allowed}" ||
            gst.__die_incompatible_opt "$opt" "$command"
        [[ -z "$2" ]] || __dic_ref["$2"]="$3"
    }
    local value='' edit_given=false
    for opt in "${@:1:count}"; do
        # Take --<name>=<value>, --<name> as true and --no-<name> as false
        value=true
        [[ "$opt" != --no-* ]] || value=false
        [[ "$opt" != *=* ]] || value="${opt#*=}"
        case "$opt" in
        --quiet) gst.__set_option all quiet "$value" ;;
        --debug) gst.__set_option all debug "$value" ;;
        --prefix=*) gst.__set_option all prefix "$value" ;;
        --no-prefix) gst.__set_option all prefix ;;
        --annotate=*) gst.__set_option split annotate "$value" ;;
        --no-annotate) gst.__set_option split annotate ;;
        --branch=*) gst.__set_option split branch "$value" ;;
        --allow-modified) gst.__set_option split allow_modified "$value" ;;
        --no-allow-modified) gst.__set_option split allow_modified "$value" ;;
        --force | --no-force) gst.__set_option split force "$value" ;;
        --onto=*) gst.__set_option split onto "$value" ;;
        --no-onto) gst.__set_option split onto ;;
        --rejoin | --no-rejoin) gst.__set_option split ;;
        --ignore-joins) gst.__set_option split ignore_joins "$value" ;;
        --no-ignore-joins) gst.__set_option split ignore_joins "$value" ;;
        --cache | --no-cache) gst.__set_option split cache "$value" ;;
        --message=*) gst.__set_option addmerge message "$value" ;;
        --squash | --no-squash) gst.__set_option addmerge squash "$value" ;;
        --detached) gst.__set_option addmerge detached "$value" ;;
        --no-detached) gst.__set_option addmerge detached "$value" ;;
        --edit) gst.__set_option edit edit "$value" && edit_given=true ;;
        --no-edit) gst.__set_option edit edit "$value" && edit_given=true ;;
        --stdout) gst.__set_option unpack stdout "$value" ;;
        --gpg-sign=* | --gpg-sign | --no-gpg-sign)
            gst.__set_option all gpg_sign "$opt"
            ;;
        *) gst.crt "unexpected option: $opt" ;;
        esac
    done
    unset -f gst.__set_option

    # Edit the message by default only where one is made without --message
    "$edit_given" || ! "$allow_edit" || [[ -n "${__dic_ref[message]}" ]] ||
        ! gst.__edits_by_default || __dic_ref[edit]=true
}

# Parse the options and run the command.
# $@: arguments of `git subtree`
gst.main() {
    gst.__check_installation
    log_quiet=false log_debug=false indent=0
    local -a args=()
    gst.__normalize_args args "$@"
    # shellcheck source=/dev/null
    source git-sh-setup
    require_work_tree
    local -A opts=()
    gst.parse_args opts "${args[@]}"
    log_quiet="${opts[quiet]}"
    log_debug="${opts[debug]}"

    # Check the prefix: split checks it later against the commit, and
    # unpack, seal and drop-cache don't need one
    local prefix="${opts[prefix]}"
    [[ -n "$prefix" ||
        "${opts[command]}" =~ ^(unpack|seal|drop-cache)$ ]] ||
        gst.crt "you must provide the --prefix option."
    case "${opts[command]}" in
    add) [[ ! -e "$prefix" ]] ||
        gst.crt "prefix '$prefix' already exists." ;;
    split | unpack | seal | drop-cache) ;;
    *) [[ -e "$prefix" ]] ||
        gst.crt "'$prefix' does not exist; use 'git subtree add'" ;;
    esac

    # Refuse what detached subtrees can't do
    ! "${opts[detached]}" || ! "${opts[squash]}" ||
        gst.crt "--squash doesn't work with detached subtrees;" \
            "use --no-detached."
    ! "${opts[detached]}" || ! "${opts[rejoin]}" ||
        gst.crt "--rejoin doesn't work with detached subtrees;" \
            "use --no-detached."

    # Remove the temporary files of any command when the script ends
    trap 'rm -rf -- "${GIT_DIR:?}/subtree-tmp.$$"' EXIT

    # Drop a slash at the end of the prefix, and `./` before and inside it,
    # which git takes for no path
    [[ -z "$prefix" ]] || opts[dir]="$(dirname "$prefix/.")"
    while [[ "${opts[dir]}" == ./?* ]]; do opts[dir]="${opts[dir]#./}"; done
    opts[dir]="${opts[dir]//\/.\//\/}"
    gst.dbg "command: {${opts[command]}}"
    gst.dbg "quiet: {${opts[quiet]}}"
    gst.dbg "dir: {${opts[dir]}}"
    gst.dbg "opts: {${args[*]:opts[count]}}"
    gst.dbg "gpg-sign: {${opts[gpg_sign]}}"
    gst.dbg
    "gst.${opts[command]//-/_}" opts "${args[@]:opts[count]}"
}

# Helpers =====================================================================

# The cache maps commits of the main history to commits of the split one,
# in split_cache, and notes the commits without the subtree in
# split_notree: two dicts of gst.split. Earlier splits with the same options
# and trailers left theirs in a directory, which makes a split incremental:
# a split commit depends only on its commit and the split commits of its
# parents, so the cache gives what a full split would.

# Find the directory of the cache for the options of this split and the
# mappings that it holds already, from --onto and the trailers in history.
# Name it <options>-<mappings>, hashes of each, so that gst.__cache_prune
# finds the caches of the same options that other trailers made.
# $1: name of the options dict
# $2: name of the result variable holding the directory
gst.__cache_dir() {
    local -n __opts_ref="$1" __res_ref="$2"
    local options_key='' entries_key='' entries='' onto='' oldrev=''
    # shellcheck disable=SC2086 # split the option like the original
    [[ -z "${__opts_ref[onto]}" ]] || onto=$(git rev-parse ${__opts_ref[onto]})
    options_key=$(printf '%s\n' 4 "${__opts_ref[dir]}" \
        "${__opts_ref[annotate]}" "${__opts_ref[gpg_sign]}" "$onto" \
        "${__opts_ref[ignore_joins]}" | git hash-object --stdin) || exit
    for oldrev in "${!split_cache[@]}"; do
        entries+="$oldrev ${split_cache[$oldrev]}"$'\n'
    done
    # Sort bytewise: the key must not depend on the locale
    entries_key=$(LC_ALL=C sort <<<"$entries" | git hash-object --stdin) ||
        exit
    local root=''
    gst.__cache_root root
    __res_ref="$root/$options_key-$entries_key"
}

# Get the directory of all caches: in the common git directory, so that all
# worktrees share them, as they share the refs that keep the split commits.
# $1: name of the result variable holding the directory
gst.__cache_root() {
    local -n __res_ref="$1"
    local common=''
    common=$(git rev-parse --git-common-dir) || exit
    __res_ref="$common/subtree-cache"
}

# Find which objects exist, with one call of git.
# $1: name of the result dict holding a key for each that does
# ${@:2}: object ids
gst.__find_present_objects() {
    local -n __dic_ref="$1"
    __dic_ref=()
    local object='' type=''
    while read -r object type; do
        [[ "$type" == missing ]] || __dic_ref["$object"]=
    done < <(printf '%s\n' "${@:2}" |
        git cat-file --batch-check='%(objectname) %(objecttype)')
    wait "$!" || exit
}

# Load the cache of earlier splits, without the commits and split commits
# that git pruned since, which also drops those that a rebase replaced. Keep
# what this split cached already.
# $1: directory of the cache
# $2: name of the result array holding the commits split before
gst.__cache_load() {
    local -n __res_ref="$2"
    __res_ref=()
    [[ -f "$1/map" ]] || return 0
    local -a lines=() saved_tips=()
    local line='' oldrev='' newrev=''
    mapfile -t lines <"$1/map"
    [[ ! -f "$1/tips" ]] || mapfile -t saved_tips <"$1/tips"

    local -a notree=()
    [[ ! -f "$1/notree" ]] || mapfile -t notree <"$1/notree"

    local -A present=()
    gst.__find_present_objects present "${lines[@]%% *}" "${lines[@]#* }" \
        "${notree[@]}" "${saved_tips[@]}"

    for line in "${lines[@]}"; do
        read -r oldrev newrev <<<"$line"
        [[ -v present[$oldrev] && -v present[$newrev] ]] || continue
        [[ -n "${split_cache[$oldrev]}" ]] || split_cache["$oldrev"]="$newrev"
    done
    for line in "${notree[@]}"; do
        [[ ! -v present[$line] ]] || split_notree["$line"]=
    done
    for line in "${saved_tips[@]}"; do
        [[ ! -v present[$line] ]] || __res_ref+=("$line")
    done
}

# Save the cache for the next split, with the commit split now as a tip, and
# keep its split commit from git's gc in the reflog of a ref, which points to
# the empty tree: `git log --all` then doesn't show the split history, and the
# entries expire after gc.reflogExpireUnreachable. Keep only the tips that
# exclude more: not those in the history of others, nor those on no branch.
# $1: directory of the cache
# $2: commit split now
# $3: its split commit
# $4: directory of the subtree, for drop-cache
# ${@:5}: commits split before
gst.__cache_save() {
    mkdir -p "$1" || gst.crt "can't create new cachedir: $1"
    local oldrev='' tip='' independent='' file='' error="can't write cache $1"
    local -a tips=()
    independent=$(git merge-base --independent "$2" "${@:5}") || exit
    mapfile -t tips <<<"$independent"
    # Write each file whole, then move it in place
    for oldrev in "${!split_cache[@]}"; do
        [[ "$oldrev" == latest_* ]] ||
            printf '%s %s\n' "$oldrev" "${split_cache[$oldrev]}"
    done >"$1/map.$$" || gst.crt "$error"
    for oldrev in "${!split_notree[@]}"; do
        printf '%s\n' "$oldrev"
    done >"$1/notree.$$" || gst.crt "$error"
    for tip in "${tips[@]}"; do
        [[ "$tip" == "$2" || -n "$(git for-each-ref --count=1 \
            --contains="$tip" refs/heads refs/remotes refs/tags)" ]] ||
            continue
        printf '%s\n' "$tip"
    done >"$1/tips.$$" || gst.crt "$error"
    printf '%s\n' "$4" >"$1/prefix.$$" || gst.crt "$error"
    for file in map notree tips prefix; do
        mv -f -- "$1/$file.$$" "$1/$file" || gst.crt "$error"
    done
    local ref="refs/subtree-cache/${1##*/}" empty_tree=''
    empty_tree=$(git hash-object -t tree -w --stdin </dev/null) || exit
    git update-ref --create-reflog -m 'subtree split' "$ref" "$3" || exit
    git update-ref -m 'subtree split' "$ref" "$empty_tree" || exit
}

# Remove the caches that others replaced, with their refs: of the same
# options, all but the 3 newest others, as a rejoin or a squash makes another
# one, and any cache unused for 90 days, also those of the original script.
# $1: directory of the cache in use
gst.__cache_prune() {
    local options="${1##*/}" now='' mtime='' cache='' stale='' kept=0
    options="${options%%-*}"
    printf -v now '%(%s)T' -1
    while read -r mtime cache; do
        cache="${cache%/}"
        [[ "$cache" != "$1" ]] || continue
        stale=false
        [[ $((now - mtime)) -lt $((90 * 86400)) ]] || stale=true
        [[ "${cache##*/}" != "$options"-* ]] || {
            kept=$((kept + 1))
            [[ $kept -le 3 ]] || stale=true
        }
        "$stale" || continue
        gst.dbg "Removing cache: $cache"
        rm -rf -- "${cache:?}" ||
            gst.crt "can't remove the cache: $cache"
        git update-ref -d "refs/subtree-cache/${cache##*/}" || exit
    done < <(stat -c '%Y %n' -- "${1%/*}"/*/ | sort -rn)
}

# Get the cached commits of those that the cache knows.
# $1: name of the result array holding them
# ${@:2}: commits
gst.__cache_get() {
    local -n __res_ref="$1"
    __res_ref=()
    local oldrev=''
    for oldrev in "${@:2}"; do
        [[ -z "${split_cache[$oldrev]}" ]] ||
            __res_ref+=("${split_cache[$oldrev]}")
    done
}

# Get the commits that the cache doesn't know.
# $1: name of the result array holding them
# ${@:2}: commits
gst.__cache_miss() {
    local -n __res_ref="$1"
    __res_ref=()
    local oldrev=''
    for oldrev in "${@:2}"; do
        [[ -n "${split_cache[$oldrev]}" ]] || __res_ref+=("$oldrev")
    done
}

# Process the parents that come later in the history than their child.
# $1: name of the options dict
# ${@:2}: parents
gst.__check_parents() {
    local -a missed=()
    gst.__cache_miss missed "${@:2}"
    local indent=$((indent + 1)) miss=''
    for miss in "${missed[@]}"; do
        [[ ! -v split_notree[$miss] ]] || continue
        gst.dbg "incorrect order: $miss"
        gst.__process_split_commit "$1" "$miss" ""
    done
}

# Note that a commit has no subtree.
# $1: commit
gst.__set_notree() {
    gst.__assert test $# = 1
    split_notree["$1"]=
}

# Cache the split commit of a commit. Only latest_old and latest_new may be
# set again.
# $1: commit, or latest_old or latest_new
# $2: commit of the split history
gst.__cache_set() {
    gst.__assert test $# = 2
    [[ "$1" == latest_old || "$1" == latest_new ||
        -z "${split_cache[$1]}" ]] ||
        gst.crt "cache for $1 already exists!"
    split_cache["$1"]="$2"
}

# Check that a revision exists.
# $1: revision
gst.__rev_exists() {
    gst.__assert test $# = 1
    git rev-parse "$1" >/dev/null 2>&1
}

# Leave the parent of a commit out of rev-list. Do nothing without a
# parent: rev-list won't list it anyway.
# $1: commit
# $2: name of the result array to add `^<commit>^` to
gst.__try_remove_previous() {
    gst.__assert test $# = 2
    local -n __res_ref="$2"
    ! gst.__rev_exists "$1^" || __res_ref+=("^$1^")
}

# Resolve the commit of a git-subtree-split trailer. Fetch it from the
# repository if one is given, as it may be a tag that isn't here.
# $1: split commit of the trailer
# $2: commit with the trailer
# $3: repository, may be empty
# $4: name of the result variable holding the commit
gst.__process_subtree_split_trailer() {
    gst.__assert test $# = 4
    local -n __res_ref="$4"
    local split="$1" commit="$2" repository="$3" resolved='' message=''
    message="could not rev-parse split hash $split from commit $commit"
    resolved="$(git rev-parse --verify --quiet "$split^{commit}")" || {
        [[ -n "$repository" ]] || {
            message+=$'\nhint: hash might be a tag, try fetching it from'
            message+=' the subtree repository:'
            message+=$'\nhint:    git fetch <subtree-repository> '"$split"
            gst.crt "$message"
        }
        git fetch "$repository" "$split" >&2
        resolved="$(git rev-parse --verify --quiet "$split^{commit}")" ||
            gst.crt "$message"
    }
    __res_ref="$resolved"
}

# Print the latest squash of the subtree and its split commit, as
# `<squash> <split>`. Take the merge of a rejoin for a squash.
# $1: directory of the subtree
# $2 (optional): repository to fetch split commits from
gst.__find_latest_squash() {
    gst.__assert test $# -ge 1
    gst.__assert test $# -le 2
    local dir="$1" repository="$2"
    gst.dbg "Looking for latest squash" \
        "(dir=$dir, repository=$repository)..."
    local indent=$((indent + 1))
    # Read the commits of the subtree with a split trailer, newest first,
    # between START and END lines: the commit, then the trailers of its message
    local sq='' main='' sub='' a='' b='' junk=''
    while read a b junk; do
        gst.dbg "$a $b $junk"
        gst.dbg "{{$sq/$main/$sub}}"
        case "$a" in
        START) sq="$b" ;;
        git-subtree-mainline:) main="$b" ;;
        git-subtree-split:)
            gst.__process_subtree_split_trailer "$b" "$sq" "$repository" sub
            ;;
        END)
            # Stop at the first commit with a split, a squash or a rejoin
            [[ -z "$sub" ]] || {
                # Take the commit that a rejoin merged for the squash
                [[ -z "$main" ]] ||
                    sq=$(git rev-parse --verify "$sq^2") || exit 1
                gst.dbg "Squash found: $sq $sub"
                printf '%s %s\n' "$sq" "$sub"
                break
            }
            sq=
            main=
            sub=
            ;;
        esac
    done < <(git log --grep="^git-subtree-dir: $dir/*\$" --all-match \
        --grep='^[[:blank:]]*git-subtree-split:' --no-show-signature \
        --pretty=format:'START %H%n%s%n%n%b%nEND%n' HEAD)
}

# Cache the splits and squashes that earlier runs made, and find the
# commits before them, to leave those out of rev-list.
# $1: directory of the subtree
# $2: commit to look from
# $3: repository to fetch split commits from, may be empty
# $4: true to take only adds, for --ignore-joins, else false
# $5: name of the result array holding the arguments `^<commit>` for rev-list
gst.__find_existing_splits() {
    gst.__assert test $# = 5
    local -n __res_ref="$5"
    __res_ref=()
    gst.dbg "Looking for prior splits..."
    local indent=$((indent + 1))
    local dir="$1" rev="$2" repository="$3"
    # Look only for adds with --ignore-joins
    local grep_format="^git-subtree-dir: $dir/*\$"
    ! "$4" || grep_format="^Add '$dir/' from commit '"
    # Read the commits like gst.__find_latest_squash, but all of them. Skip
    # those without a split trailer, which carry nothing here, such as the
    # large messages of detached commits.
    local sq='' main='' sub='' a='' b='' junk=''
    while read a b junk; do
        case "$a" in
        START) sq="$b" ;;
        git-subtree-mainline:) main="$b" ;;
        git-subtree-split:)
            gst.__process_subtree_split_trailer "$b" "$sq" "$repository" sub
            ;;
        END)
            gst.dbg "Main is: '$main'"
            # Map a squash, which has only a split trailer, to its split
            [[ -n "$main" || -z "$sub" ]] || {
                gst.dbg "  Squash: $sq from $sub"
                gst.__cache_set "$sq" "$sub"
            }
            # Map the mainline commit of a split or rejoin to the split, and
            # leave the history before both out
            [[ -z "$main" || -z "$sub" ]] || {
                gst.dbg "  Prior: $main -> $sub"
                gst.__cache_set "$main" "$sub"
                gst.__cache_set "$sub" "$sub"
                gst.__try_remove_previous "$main" "$5"
                gst.__try_remove_previous "$sub" "$5"
            }
            main=
            sub=
            ;;
        esac
    done < <(git log --grep="$grep_format" --all-match \
        --grep='^[[:blank:]]*git-subtree-split:' --no-show-signature \
        --pretty=format:'START %H%n%s%n%n%b%nEND%n' "$rev")
    wait "$!" || exit
}

# Copy a commit onto another tree, with the author, committer and message of
# the original.
# $1: name of the options dict
# $2: commit
# $3: tree
# $4: options for the parents, as ` -p <commit>` each
# $5: name of the result variable holding the copy
gst.__copy_commit() {
    gst.__assert test $# = 5
    local -n __opts_ref="$1" __res_ref="$5"
    gst.dbg copy_commit "{$2}" "{$3}" "{$4}"
    __res_ref=$(gst.__commit_tree_as "$3" "$4" "${__opts_ref[annotate]}" \
        "${__opts_ref[gpg_sign]}" < <(gst.__print_commit_info "$2")) ||
        gst.crt "can't copy commit $2"
}

# Print the author, committer and message of a commit, for a copy of it.
# Leave the pack out of the message of a detached commit.
# $1: commit
gst.__print_commit_info() {
    local format='%an%n%ae%n%aD%n%cn%n%ce%n%cD%n'
    [[ -n "${split_virtual[$1]}" ]] || format+='%B'
    git log -1 --no-show-signature --pretty=format:"$format" "$1"
    [[ -z "${split_virtual[$1]}" ]] || gst.__print_message_without_pack "$1"
}

# Commit a tree with the author, committer and message that stdin gives, as
# `git log` prints them, and print the commit. Set git's vars in a subshell.
# $1: tree
# $2: options for the parents, as ` -p <commit>` each
# $3: annotation, put before the message
# $4: option to sign the commit, may be empty
gst.__commit_tree_as() (
    read GIT_AUTHOR_NAME
    read GIT_AUTHOR_EMAIL
    read GIT_AUTHOR_DATE
    read GIT_COMMITTER_NAME
    read GIT_COMMITTER_EMAIL
    read GIT_COMMITTER_DATE
    export GIT_AUTHOR_NAME GIT_AUTHOR_EMAIL GIT_AUTHOR_DATE \
        GIT_COMMITTER_NAME GIT_COMMITTER_EMAIL GIT_COMMITTER_DATE
    # The rest of stdin is the message, after the annotation
    # shellcheck disable=SC2086 # split the option like the original
    {
        printf '%s' "$3"
        cat
    } | git commit-tree $4 "$1" $2
)

# Print the message of a rejoin.
# $1: directory of the subtree
# $2: commit of the main history
# $3: split commit
# $4: message, may be empty for the default
gst.__rejoin_msg() {
    gst.__assert test $# = 4
    local dir="$1" latest_old="$2" latest_new="$3" commit_message="$4"
    [[ -n "$commit_message" ]] ||
        commit_message="Split '$dir/' into commit '$latest_new'"
    printf '%s\n' "$commit_message" '' "git-subtree-dir: $dir" \
        "git-subtree-mainline: $latest_old" "git-subtree-split: $latest_new"
}

# Print the message of a squash, with the commits it squashes.
# $1: directory of the subtree
# $2: subtree commit of the last squash, may be empty
# $3: new subtree commit
gst.__squash_msg() {
    gst.__assert test $# = 3
    local dir="$1" oldsub="$2" newsub="$3" newsub_short=''
    newsub_short=$(git rev-parse --short "$newsub")
    # Describe the first squash by its content, the next by their commits
    [[ -n "$oldsub" ]] || {
        printf '%s\n' "Squashed '$dir/' content from commit $newsub_short"
    }
    [[ -z "$oldsub" ]] || {
        local oldsub_short=''
        oldsub_short=$(git rev-parse --short "$oldsub")
        printf '%s\n' \
            "Squashed '$dir/' changes from $oldsub_short..$newsub_short" ''
        git log --no-show-signature --pretty=tformat:'%h %s' \
            "$oldsub..$newsub"
        git log --no-show-signature --pretty=tformat:'REVERT: %h %s' \
            "$newsub..$oldsub"
    }
    printf '%s\n' '' "git-subtree-dir: $dir" "git-subtree-split: $newsub"
}

# Get the tree of a commit.
# $1: commit
# $2: name of the result variable holding the tree
gst.__toptree_for_commit() {
    gst.__assert test $# = 2
    local -n __res_ref="$2"
    __res_ref=$(git rev-parse --verify "$1^{tree}") || exit
}

# Get the tree of a directory in a commit, empty if it isn't there or is a
# submodule.
# $1: commit
# $2: directory
# $3: name of the result variable holding the tree
gst.__subtree_for_commit() {
    gst.__assert test $# = 3
    local -n __res_ref="$3"
    __res_ref=''
    # Take the first tree, and skip submodules
    local mode='' type='' object='' name=''
    # shellcheck disable=SC2034 # read mode for the position of type
    while read mode type object name; do
        gst.__assert test "$name" = "$2"
        case "$type" in
        commit) continue ;;
        tree)
            __res_ref="$object"
            break
            ;;
        *)
            gst.crt "tree entry is of type $type, expected tree or" \
                "commit"
            ;;
        esac
    done < <(git ls-tree "$1" -- "$2")
}

# Commit a squash of the subtree at a commit, after the last squash if any,
# and print it.
# $1: directory of the subtree
# $2: option to sign the commit, may be empty
# $3: last squash commit, may be empty
# $4: subtree commit of the last squash, may be empty
# $5: new subtree commit
gst.__new_squash_commit() {
    gst.__assert test $# = 5
    local dir="$1" old="$3" oldsub="$4" newsub="$5" tree=''
    gst.__toptree_for_commit "$newsub" tree
    # shellcheck disable=SC2086 # split the option like the original
    [[ -z "$old" ]] || {
        gst.__squash_msg "$dir" "$oldsub" "$newsub" |
            git commit-tree $2 "$tree" -p "$old" || exit
        return
    }
    # shellcheck disable=SC2086 # split the option like the original
    gst.__squash_msg "$dir" "" "$newsub" |
        git commit-tree $2 "$tree" || exit
}

# Get the split commit of a commit: an identical parent, unless history
# along another parent must be kept, else a copy on the new parents.
# $1: name of the options dict
# $2: commit
# $3: tree of the subtree in it
# $4: split commits of its parents, separated by blanks
# $5: name of the result variable holding the split commit
gst.__copy_or_skip() {
    gst.__assert test $# = 5
    local -n __res_ref="$5"
    gst.__assert test -n "$3"

    # Find a parent with the same tree, and the parent options of the copy
    local parent='' ptree='' identical='' nonidentical='' copycommit=false
    local mergebase='' p=''
    # shellcheck disable=SC2206 # split the list like the original
    local -a newparent_list=($4)
    for parent in "${newparent_list[@]}"; do
        # Ask git only for the trees of commits this run didn't split
        ptree="${split_trees[$parent]}"
        [[ -n "$ptree" ]] || gst.__toptree_for_commit "$parent" ptree
        [[ -n "$ptree" ]] || continue
        # An identical parent could be used in place of this commit. With
        # two, check whether one is an ancestor of the other, else copy.
        [[ "$ptree" != "$3" ]] || {
            [[ -n "$identical" ]] || identical="$parent"
            [[ "$identical" == "$parent" ]] || {
                mergebase=$(git merge-base "$identical" "$parent")
                [[ "$identical" != "$mergebase" ]] || identical="$parent"
                [[ "$identical" == "$parent" || "$parent" == "$mergebase" ]] ||
                    copycommit=true
            }
        }
        [[ "$ptree" == "$3" ]] || nonidentical="$parent"

        # Sometimes both old parents map to the same new one: take it once
        [[ "$p " == *" -p $parent "* ]] || p+=" -p $parent"
    done

    # Keep the history along the other branch
    local extras=''
    [[ -z "$identical" || -z "$nonidentical" ]] || {
        extras=$(git rev-list --count "$identical..$nonidentical")
        [[ "$extras" -eq 0 ]] || copycommit=true
    }
    [[ -z "$identical" ]] || "$copycommit" || {
        __res_ref="$identical"
        return
    }
    gst.__copy_commit "$1" "$2" "$3" "$p" "$5"
}

# Stop if the working tree or the index has changes.
gst.__ensure_clean() {
    gst.__assert test $# = 0
    git diff-index HEAD --exit-code --quiet 2>&1 ||
        gst.crt "working tree has modifications.  Cannot add."
    git diff-index --cached HEAD --exit-code --quiet 2>&1 ||
        gst.crt "index has modifications.  Cannot add."
}

# Stop if a name can't be a branch.
# $1: name
gst.__ensure_valid_ref_format() {
    gst.__assert test $# = 1
    git check-ref-format "refs/heads/$1" ||
        gst.crt "'$1' does not look like a ref"
}

# Split a commit, after the parents it needs, and cache the result.
# $1: name of the options dict
# $2: commit
# $3: its parents from rev-list, separated by blanks. Commits processed out
#     of order read them from the repository.
gst.__process_split_commit() {
    gst.__assert test $# = 3
    local -n __opts_ref="$1"
    local rev="$2" parents="$3"
    # Count the commits that rev-list gave and those it gave too late
    [[ $indent -ne 0 ]] || revcount=$((revcount + 1))
    [[ $indent -eq 0 ]] || {
        parents=$(git rev-parse "$rev^@")
        extracount=$((extracount + 1))
    }
    # Add the subtree commits that a detached commit merged
    [[ -z "${split_virtual[$rev]}" ]] || parents+=" ${split_virtual[$rev]}"
    gst.__progress "$revcount/$revmax ($createcount) [$extracount]"

    # Skip a commit split already
    gst.dbg "Processing commit: $rev"
    local indent=$((indent + 1))
    local -a exists=()
    gst.__cache_get exists "$rev"
    [[ ${#exists[@]} -eq 0 ]] || {
        gst.dbg "prior: ${exists[0]}"
        return
    }

    # Split the parents first, and find their split commits
    createcount=$((createcount + 1))
    gst.dbg "parents: $parents"
    # shellcheck disable=SC2206 # split the list like the original
    local -a parent_list=($parents)
    local -a newparent_list=()
    gst.__check_parents "$1" "${parent_list[@]}"
    gst.__cache_get newparent_list "${parent_list[@]}"
    # Join them with newlines, like the original
    local newparents=''
    printf -v newparents '%s\n' "${newparent_list[@]}"
    newparents="${newparents%$'\n'}"
    gst.dbg "newparents: $newparents"

    # A commit without the subtree: is it a mainline one? Does it matter?
    local tree=''
    gst.__subtree_for_commit "$rev" "${__opts_ref[dir]}" tree
    gst.dbg "tree is: $tree"
    [[ -z "${split_virtual[$rev]}" ]] || "${__opts_ref[allow_modified]}" ||
        gst.__check_sealed_tree "$rev" "${__opts_ref[dir]}" "$tree"
    [[ -n "$tree" ]] || {
        gst.__set_notree "$rev"
        [[ -z "$newparents" ]] || gst.__cache_set "$rev" "$rev"
        return
    }

    local newrev=''
    gst.__copy_or_skip "$1" "$rev" "$tree" "$newparents" newrev
    gst.dbg "newrev is: $newrev"
    split_trees["$newrev"]="$tree"
    gst.__cache_set "$rev" "$newrev"
    gst.__cache_set latest_new "$newrev"
    gst.__cache_set latest_old "$rev"
}

# Detached subtrees ===========================================================

# A detached add or merge has HEAD as its only parent. Its message names the
# subtree commit it merged in a trailer git-subtree-parent, which split takes
# as a further parent, and carries that commit and the objects of its tree
# that the main tree lacks, as a pack. Its history stays out: the commit is
# marked shallow. The pack sits in base64 between armor lines before the
# trailers, as git parses trailers in time quadratic in their size. As the
# pack relies on the subtree in the commit, a trailer git-subtree-tree has
# the hash of its tree, to notice a commit that was changed afterwards.

# Get the directory for temporary files, which gst.main removes at the end.
# $1: name of the result variable holding the directory
gst.__tmp_dir() {
    local -n __res_ref="$1"
    mkdir -p -- "$GIT_DIR/subtree-tmp.$$" ||
        gst.crt "can't create $GIT_DIR/subtree-tmp.$$"
    __res_ref="$GIT_DIR/subtree-tmp.$$"
}

# Write a subtree commit, with the objects of its tree that some trees lack,
# as an armored block of base64. Stop above subtree.detachedPackLimit.
# $1: subtree commit
# $2: file to write the block to
# ${@:3}: trees whose objects to leave out
gst.__write_pack_block() {
    gst.__assert test $# -ge 2
    local -
    set -o pipefail
    local pack="$2.pack" encoded="$2.base64" size='' limit='' length=''
    {
        printf '%s\n' "$1"
        git rev-list --objects "$1^{tree}" --not "${@:3}"
    } | git pack-objects -q --stdout >"$pack" || gst.crt "can't pack $1"

    # Keep messages of a size that git and its users handle well
    size=$(stat -c %s -- "$pack") || exit
    limit=$(git config --type=int --default=10m \
        subtree.detachedPackLimit) || exit
    [[ $size -le $limit ]] ||
        gst.crt "the objects of $1 take $size bytes, more than" \
            "subtree.detachedPackLimit ($limit). Merge with --no-detached," \
            "or raise the limit."
    [[ $size -le 1048576 ]] ||
        gst.wrn "the message carries $size bytes of objects of $1"

    base64 -w 76 -- "$pack" >"$encoded" || exit
    length=$(stat -c %s -- "$encoded") || exit
    {
        printf -- '-----BEGIN GIT SUBTREE PACK %s-----\n' "$length"
        cat -- "$encoded"
        printf '%s\n' '-----END GIT SUBTREE PACK-----'
    } >"$2" || gst.crt "can't write $2"
    rm -f -- "${pack:?}" "${encoded:?}"
}

# Write the message of a detached commit: the msg, the pack, and the trailers.
# $1: file to write it to
# $2: message
# $3: file with the pack, of gst.__write_pack_block
# $4: directory of the subtree
# $5: subtree commit merged
# $6: tree of the subtree in the commit, empty if not known yet
gst.__write_detached_msg() {
    gst.__assert test $# = 6
    {
        printf '%s\n\n' "$2"
        cat -- "$3"
        printf '%s\n' '' "git-subtree-dir: $4" "git-subtree-parent: $5"
        [[ -z "$6" ]] || printf '%s\n' "git-subtree-tree: $6"
    } >"$1" || gst.crt "can't write $1"
}

# Print the pack in the message of a detached commit.
# $1: commit
# return: 1 if it has none
gst.__print_pack() (
    set -o pipefail
    local begin='-----BEGIN GIT SUBTREE PACK ' line='' length=''
    {
        while IFS= read -r line; do
            [[ "$line" != "$begin"*----- ]] || break
        done
        length="${line#"$begin"}"
        length="${length%-----}"
        [[ "$length" =~ ^[0-9]+$ ]] || exit 1
        head -c "$length"
    } < <(git cat-file commit "$1") | base64 -d
)

# Write the parts of a message before and after the pack to the files before
# and after. Without a pack, leave after empty.
# $1: commit
# $2: directory to write them to
gst.__split_message() {
    gst.__assert test $# = 2
    local LC_ALL=C begin='-----BEGIN GIT SUBTREE PACK '
    local end='-----END GIT SUBTREE PACK-----' line='' found=false offset=0
    git log -1 --no-show-signature --pretty=format:%B "$1" >"$2/message" ||
        exit
    # Find the byte offset of the block, as a file can be read from there
    while IFS= read -r line; do
        [[ "$line" != "$begin"*----- ]] || {
            found=true
            break
        }
        offset=$((offset + ${#line} + 1))
    done <"$2/message"
    "$found" || {
        mv -f -- "$2/message" "$2/before" || exit
        : >"$2/after"
        return
    }
    # Leave out the BEGIN line, the base64, the END line and a blank line,
    # after checking that the END line is where the length says
    local length="${line#"$begin"}"
    length="${length%-----}"
    [[ "$length" =~ ^[0-9]+$ ]] ||
        gst.crt "the pack in the message of $1 is damaged"
    local end_offset=$((offset + ${#line} + 1 + length)) found_end=''
    found_end=$(tail -c "+$((end_offset + 1))" -- "$2/message" |
        head -c "${#end}") || exit
    [[ "$found_end" == "$end" ]] ||
        gst.crt "the pack in the message of $1 is damaged"
    head -c "$offset" -- "$2/message" >"$2/before" || exit
    tail -c "+$((end_offset + ${#end} + 2 + 1))" -- "$2/message" \
        >"$2/after" || exit
}

# Print the message of a detached commit for a copy: without its pack, and
# without the recorded tree, which the copy has at its root.
# $1: commit
gst.__print_message_without_pack() {
    local tmp='' line=''
    gst.__tmp_dir tmp
    gst.__split_message "$1" "$tmp"
    cat -- "$tmp/before"
    while IFS= read -r line; do
        [[ "$line" == git-subtree-tree:* ]] || printf '%s\n' "$line"
    done <"$tmp/after"
    # Print a last line without a line break as it is
    printf '%s' "$line"
}

# Get the values of a trailer of a commit. In a detached commit, find it also
# where text was added below: git reads only the last paragraph.
# $1: commit
# $2: trailer
# $3: name of the result variable holding them, separated by blanks
gst.__get_trailer() {
    gst.__assert test $# = 3
    local -n __res_ref="$3"
    local format="%(trailers:key=$2,valueonly,separator=%x20)" values=''
    values=$(git log -1 --no-show-signature --format="$format" "$1") ||
        exit
    [[ -z "$values" ]] || {
        __res_ref="$values"
        return
    }
    local tmp='' key='' value=''
    gst.__tmp_dir tmp
    gst.__split_message "$1" "$tmp"
    while read -r key value; do
        [[ "$key" != "$2:" ]] || values+=" $value"
    done <"$tmp/after"
    __res_ref="${values# }"
}

# Stop if the subtree in a detached commit isn't the one that the commit was
# made with, e.g. after an amend: the split history would diverge, and the
# pack may lack objects in other clones. Pass commits without the trailer.
# $1: commit
# $2: directory of the subtree
# $3: tree of the subtree in the commit, may be empty
gst.__check_sealed_tree() {
    gst.__assert test $# = 3
    local recorded='' message=''
    gst.__get_trailer "$1" git-subtree-tree recorded
    [[ -n "$recorded" && "$recorded" != "$3" ]] || return 0
    message="'$2' in detached commit $1 was changed after the"
    message+=" commit was made"
    message+=$'\nhint: move the change into a commit of its own, or, if it is'
    message+=' intended, run'
    message+=$'\nhint: "git subtree seal" on that commit. After a rebase,'
    message+=' seal all with'
    message+=$'\nhint:    git rebase --exec "git subtree seal" '"$1^"
    message+=$'\nhint: To split it as it is, use "git subtree split'
    message+=' --allow-modified".'
    gst.crt "$message"
}

# Find the detached commits of a subtree, and the commits they merged.
# $1: directory of the subtree, empty for all subtrees
# $2: commit to look from
# $3: name of the result dict holding the merged commits of each detached
#     commit, separated by blanks
gst.__find_virtual_parents() {
    gst.__assert test $# = 3
    local -n __dic_ref="$3"
    __dic_ref=()
    local -a greps=(--grep='^git-subtree-parent: ')
    [[ -z "$1" ]] ||
        greps+=(--grep="^git-subtree-dir: $1/*\$" --all-match)
    local commit='' merged=''
    local format='%H %(trailers:key=git-subtree-parent'
    format+=',valueonly,separator=%x20)'
    while read -r commit merged; do
        [[ -n "$merged" ]] ||
            gst.__get_trailer "$commit" git-subtree-parent merged
        [[ -n "$merged" ]] || continue
        # shellcheck disable=SC2086 # split the list of commits
        gst.__check_object_ids "$commit" $merged
        __dic_ref["$commit"]="$merged"
    done < <(git log "${greps[@]}" --no-show-signature --format="$format" "$2")
    wait "$!" || exit
}

# Stop unless the commits that a detached commit names are full object ids:
# they come from messages, and reach git's arguments and .git/shallow.
# $1: detached commit
# ${@:2}: commits it names
gst.__check_object_ids() {
    local id=''
    for id in "${@:2}"; do
        [[ "$id" =~ ^[0-9a-f]{40}([0-9a-f]{24})?$ ]] ||
            gst.crt "invalid git-subtree-parent '$id' in commit $1"
    done
}

# Restore the commits that detached commits merged, where they are missing,
# from their messages, and mark them shallow: their history stays out.
# $1: name of the dict of gst.__find_virtual_parents
gst.__restore_virtual_parents() {
    gst.__assert test $# = 1
    local -n __dict_ref="$1"
    [[ ${#__dict_ref[@]} -ne 0 ]] || return 0
    local -
    set -o pipefail

    local commit='' merged=''
    # shellcheck disable=SC2206 # split the lists of commits
    local -a all_merged=(${__dict_ref[*]})
    local -A present=()
    gst.__find_present_objects present "${all_merged[@]}"

    # Find the detached commits whose merged ones are missing
    local -a carriers=() restored=() merged_list=()
    for commit in "${!__dict_ref[@]}"; do
        # shellcheck disable=SC2206 # split the list of commits
        merged_list=(${__dict_ref[$commit]})
        for merged in "${merged_list[@]}"; do
            [[ -v present[$merged] ]] || break
        done
        [[ ! -v present[$merged] ]] || continue
        carriers+=("$commit")
        restored+=("${merged_list[@]}")
    done

    # Unpack into a quarantine first, so that a pack that lacks objects
    # leaves nothing behind that breaks fsck and gc
    [[ ${#carriers[@]} -eq 0 ]] || {
        local tmp='' objects=''
        gst.__tmp_dir tmp
        mkdir -p -- "$tmp/objects" || exit
        objects=$(git rev-parse --path-format=absolute --git-path objects) ||
            exit
        for commit in "${carriers[@]}"; do
            gst.dbg "Restoring the subtree commits of $commit"
            (
                export GIT_OBJECT_DIRECTORY="$tmp/objects"
                export GIT_ALTERNATE_OBJECT_DIRECTORIES="$objects"
                gst.__print_pack "$commit" | git unpack-objects -q || exit 1
                # shellcheck disable=SC2086 # split the list of commits
                gst.__has_whole_trees ${__dict_ref[$commit]}
            ) || gst.crt "can't restore ${__dict_ref[$commit]}: the" \
                "pack of commit $commit is damaged or lacks objects, e.g." \
                "after an amend or a rebase."$'\n'"hint: fetch it from the" \
                "subtree repository: git fetch <repository> <ref>"
        done
        for commit in "${carriers[@]}"; do
            gst.__print_pack "$commit" | git unpack-objects -q ||
                gst.crt "can't unpack the pack of $commit"
        done
    }
    gst.__update_shallow restored "${all_merged[@]}"
}

# Check that commits and all objects of their trees exist.
# $@: commits
gst.__has_whole_trees() {
    git rev-list --objects --quiet "${@/%/^{tree\}}" >/dev/null 2>&1
}

# Mark commits shallow, and drop the marks of others whose history is
# complete now, e.g. after a fetch. Write the file through a lock, like git.
# $1: name of the array of commits to mark
# ${@:2}: commits whose marks to drop if their history is complete
gst.__update_shallow() {
    gst.__assert test $# -ge 1
    local -n __arr_ref="$1"
    local file='' line='' commit='' changed=false
    file=$(git rev-parse --git-path shallow) || exit
    local -A marks=()
    [[ ! -f "$file" ]] || while read -r line; do
        [[ -z "$line" ]] || marks["$line"]=
    done <"$file"

    for commit in "${__arr_ref[@]}"; do
        [[ ! -v marks[$commit] ]] || continue
        marks["$commit"]=
        changed=true
    done

    # Check only the marks of these commits, not those of `clone --depth`
    local -a marked=() complete=()
    for commit in "${@:2}"; do
        [[ ! -v marks[$commit] ]] || marked+=("$commit")
    done
    gst.__find_complete_histories complete "${marked[@]}"
    for commit in "${complete[@]}"; do
        gst.dbg "History of $commit is complete: unmark it"
        unset 'marks[$commit]'
        changed=true
    done

    "$changed" || return 0
    (set -C && : >"$file.lock") 2>/dev/null || gst.crt "can't lock $file"
    [[ ${#marks[@]} -ne 0 ]] || {
        rm -f -- "${file:?}" "${file:?}.lock"
        return
    }
    printf '%s\n' "${!marks[@]}" >"$file.lock" || {
        rm -f -- "${file:?}.lock"
        gst.crt "can't write $file.lock"
    }
    mv -f -- "$file.lock" "$file" || {
        rm -f -- "${file:?}.lock"
        gst.crt "can't write $file"
    }
}

# Find the shallow commits whose parents and their history exist.
# $1: name of the result array holding them
# ${@:2}: commits marked shallow
gst.__find_complete_histories() {
    gst.__assert test $# -ge 1
    local -n __res_ref="$1"
    __res_ref=()
    [[ $# -gt 1 ]] || return 0
    # Read the parents from the commits themselves: the marks hide them
    local LC_ALL=C oid='' type='' size='' content='' key='' value=''
    local -A parents_of=()
    while read -r oid type size; do
        [[ "$type" != missing ]] || continue
        read -r -N "$size" content
        read -r
        while read -r key value; do
            [[ -n "$key" ]] || break
            [[ "$key" != parent ]] || parents_of["$oid"]+="$value "
        done <<<"$content"
    done < <(printf '%s\n' "${@:2}" | git cat-file --batch)

    # Walk the history of those whose parents exist
    local parent=''
    # shellcheck disable=SC2206 # split the lists of parents
    local -a all_parents=(${parents_of[*]})
    local -A present=()
    gst.__find_present_objects present "${all_parents[@]}"
    local all=''
    for oid in "${!parents_of[@]}"; do
        all=true
        for parent in ${parents_of[$oid]}; do
            [[ -v present[$parent] ]] || all=false
        done
        "$all" || continue
        # shellcheck disable=SC2086 # split the list of parents
        git rev-list --quiet ${parents_of[$oid]} >/dev/null 2>&1 || continue
        __res_ref+=("$oid")
    done
}

# Let the user edit a commit message, like git commit. Stop if it is empty.
# $1: message to start with
# $2: comment to show below it
# $3: name of the result variable holding the message
gst.__edit_message() {
    gst.__assert test $# = 3
    local -n __res_ref="$3"
    # Use the file of git commit, which editors know, and which stays there
    # if the command fails later
    local file='' edited=''
    file=$(git rev-parse --git-path COMMIT_EDITMSG) || exit
    {
        printf '%s\n\n' "$1"
        printf '%s\n' "$2" | git stripspace --comment-lines
    } >"$file" || gst.crt "can't write $file"
    git_editor "$file" || gst.crt "the editor failed; the message is in $file"
    edited=$(git stripspace --strip-comments <"$file") || exit
    [[ -n "$edited" ]] || gst.crt "aborted: the commit message is empty"
    __res_ref="$edited"
}

# Commands ====================================================================

# Add a commit, or a ref of a repository, as the subtree.
# $1: name of the options dict
# $2: commit, or repository
# $3 (optional): ref of the repository
gst.add() {
    local -n __opts_ref="$1"
    shift
    gst.__ensure_clean
    [[ $# -eq 1 || $# -eq 2 ]] || {
        gst.crt "parameters were '$*'"$'\n'"Provide either a commit or a" \
            "repository and commit."
    }
    # Option 1: add a single commit in this repository (gst add <ref>)
    [[ $# -ne 1 ]] || {
        git rev-parse -q --verify "$1^{commit}" >/dev/null ||
            gst.crt "'$1' does not refer to a commit"
        gst.__add_commit "${!__opts_ref}" "$1"
        return
    }
    # Option 1: add a remote repository (gst add <remote> <ref>)
    gst.__ensure_valid_ref_format "$2"
    gst.__add_repository "${!__opts_ref}" "$@"
}

# Fetch a ref of a repository and add it as the subtree.
# $1: name of the options dict
# $2: repository
# $3: ref
gst.__add_repository() {
    gst.__assert test $# = 3
    printf '%s\n' "git fetch ${*:2}"
    git fetch "${@:2}" || exit
    gst.__add_commit "$1" FETCH_HEAD
}

# Add a commit as the subtree, merged, squashed or detached.
# $1: name of the options dict
# $2: commit, checked by gst.add
gst.__add_commit() {
    gst.__assert test $# = 2
    local -n __opts_ref="$1"
    local dir="${__opts_ref[dir]}" gpg_sign="${__opts_ref[gpg_sign]}"
    local squash="${__opts_ref[squash]}" rejoin="${__opts_ref[rejoin]}"
    local detached="${__opts_ref[detached]}" rev='' headrev='' tmp=''
    rev=$(git rev-parse --verify "$2^{commit}") || exit
    headrev=$(git rev-parse --verify HEAD) || exit
    gst.__tmp_dir tmp
    gst.dbg "Adding $dir as '$rev'..."

    # Make what can fail before the index and the working tree change. The
    # tree of a detached add is the subtree: its pack holds only the commit.
    local subtree=''
    ! "$detached" || {
        gst.__toptree_for_commit "$rev" subtree
        gst.__write_pack_block "$rev" "$tmp/pack" "$subtree"
    }
    # Merge with HEAD, unless it is the commit itself, and with the commit or
    # its squash. A detached commit names it in the message instead.
    local -a parents=()
    [[ "$headrev" == "$rev" ]] || parents=(-p "$headrev")
    ! "$squash" ||
        rev=$(gst.__new_squash_commit "$dir" "$gpg_sign" "" "" "$rev") || exit
    "$detached" || parents+=(-p "$rev")

    # Take the message, and add the trailers after it: a squash has them
    # itself, and the message of a rejoin has them already
    local message="${__opts_ref[message]}"
    local comment="Enter the commit message for adding '$dir/'. Lines like"
    comment+=$' this\nare left out, and an empty message aborts the add.'
    "$squash" || comment+=$'\nThe trailers of git subtree are added below it.'
    [[ -n "$message" ]] || message="Add '$dir/' from commit '$rev'"
    [[ -n "${__opts_ref[message]}" ]] || ! "$squash" ||
        message="Merge commit '$rev' as '$dir'"
    ! "${__opts_ref[edit]}" ||
        gst.__edit_message "$message" "$comment" message
    ! "$detached" || gst.__write_detached_msg "$tmp/message" "$message" \
        "$tmp/pack" "$dir" "$rev" "$subtree"
    "$detached" || {
        printf '%s\n' "$message"
        "$squash" || "$rejoin" || printf '%s\n' '' "git-subtree-dir: $dir" \
            "git-subtree-mainline: $headrev" "git-subtree-split: $rev"
    } >"$tmp/message" || gst.crt "can't write $tmp/message"

    # Put the subtree into the index, except for a rejoin, and commit it
    local tree='' commit=''
    "$rejoin" || git read-tree --prefix="$dir" "$rev" || exit
    git checkout -- "$dir" || exit
    tree=$(git write-tree) || exit
    # shellcheck disable=SC2086 # split the option like the original
    commit=$(git commit-tree $gpg_sign "$tree" "${parents[@]}" \
        -F "$tmp/message") || exit
    git reset "$commit" || exit
    gst.inf >&2 "Added dir '$dir'"
}

# Split the history of the subtree, and print its last commit.
# $1: name of the options dict
# $2 (optional): commit to split, HEAD by default
# $3 (optional): repository to fetch split commits from
gst.split() {
    local -n __opts_ref="$1"
    shift
    local options="${!__opts_ref}" dir="${__opts_ref[dir]}"
    # Find the commit, and check the prefix in it, not in the working tree
    [[ $# -le 2 ]] || gst.crt "you must provide exactly one revision," \
        "and optionally a repository.  Got: '$*'"
    local name=HEAD rev='' repository="$2"
    [[ $# -eq 0 ]] || name="$1"
    rev=$(git rev-parse -q --verify "$name^{commit}") ||
        gst.crt "'$name' does not refer to a commit"
    git cat-file -e "$rev:$dir" 2>/dev/null ||
        gst.crt "'$dir' does not exist; use 'git subtree add'"
    ! "${__opts_ref[rejoin]}" || gst.__ensure_clean

    gst.dbg "Splitting $dir..."
    # Restore the subtree commits that detached commits merged, which are
    # further parents of them for split
    local -A split_virtual=()
    gst.__find_virtual_parents "$dir" "$rev" split_virtual
    gst.__restore_virtual_parents split_virtual
    local -A split_cache=() split_notree=()
    # Map its commits to themselves if the history of --onto is the subtree
    local onto="${__opts_ref[onto]}"
    [[ -z "$onto" ]] || {
        gst.dbg "Reading history for --onto=$onto..."
        local onto_rev=''
        # shellcheck disable=SC2086 # split the option like the original
        while read onto_rev; do
            gst.dbg "cache: $onto_rev"
            gst.__cache_set "$onto_rev" "$onto_rev"
        done < <(git rev-list $onto)
        wait "$!" || exit
    }
    # Map the splits of earlier runs, and leave the history before them out
    local -a excludes=()
    gst.__find_existing_splits "$dir" "$rev" "$repository" \
        "${__opts_ref[ignore_joins]}" excludes

    # Load the cache of earlier splits with these options and mappings,
    # unless --no-cache, and leave the commits they split out
    local cachedir=''
    local -a tips=()
    gst.__cache_dir "$options" cachedir
    # Map those subtree commits to themselves, as a merge would.
    # Their commits name them, so the key of the cache needs them not.
    local merged=''
    # shellcheck disable=SC2048 # split the lists of commits
    for merged in ${split_virtual[*]}; do
        [[ -n "${split_cache[$merged]}" ]] ||
            gst.__cache_set "$merged" "$merged"
    done
    gst.dbg "Using cachedir: $cachedir" >&2
    "${__opts_ref[cache]}" || rm -rf -- "${cachedir:?}" ||
        gst.crt "can't delete old cachedir: $cachedir"
    gst.__cache_load "$cachedir" tips
    excludes+=("${tips[@]/#/^}")

    # Split the commits, parents first, as far as rev-list knows them. Don't
    # restrict rev-list to the directory: some parents have the subtree at
    # their root, which wouldn't match. List them once, for the count too.
    # Keep the trees of the split commits, for gst.__copy_or_skip
    local -A split_trees=()
    local revmax=0 revcount=0 createcount=0 extracount=0 line=''
    local commit='' parents=''
    local -a lines=()
    mapfile -t lines < <(git rev-list \
        --topo-order --reverse --parents "$rev" "${excludes[@]}")
    wait "$!" || exit
    revmax=${#lines[@]}
    for line in "${lines[@]}"; do
        read commit parents <<<"$line"
        gst.__process_split_commit "$options" "$commit" "$parents"
    done
    # Split the commit itself if an earlier split left it out
    [[ -n "${split_cache[$rev]}" || -v split_notree[$rev] ]] ||
        gst.__process_split_commit "$options" "$rev" \
            "$(git rev-parse "$rev^@")"

    # Take the split commit of the commit, or, if it has no subtree, the last
    local latest_new="${split_cache[$rev]}" latest_old="$rev"
    [[ ! -v split_notree[$rev] ]] || {
        latest_new="${split_cache[latest_new]}"
        latest_old="${split_cache[latest_old]}"
    }
    [[ -n "$latest_new" ]] || gst.crt "no new revisions were found"
    gst.__cache_save "$cachedir" "$rev" "$latest_new" "$dir" "${tips[@]}"
    gst.__cache_prune "$cachedir"

    # Merge the split history back, as an add the first time, with the
    # message of a rejoin
    ! "${__opts_ref[rejoin]}" || {
        gst.dbg "Merging split branch into HEAD..."
        __opts_ref[message]="$(gst.__rejoin_msg "$dir" "$latest_old" \
            "$latest_new" "${__opts_ref[message]}")" || exit
        # Run it in a subshell like the original: its errors only stop it
        local squash=''
        squash="$(gst.__find_latest_squash "$dir")"
        [[ -n "$squash" ]] || gst.add "$options" "$latest_new" >&2 || exit
        [[ -z "$squash" ]] || gst.merge "$options" "$latest_new" >&2 || exit
    }
    # Create or move the branch, only along its own history unless --force,
    # e.g. after a reset of the main history
    local branch="${__opts_ref[branch]}"
    [[ -z "$branch" ]] || {
        local action='Created'
        ! gst.__rev_exists "refs/heads/$branch" || {
            action='Updated'
            git merge-base --is-ancestor "$branch" "$latest_new" ||
                action='Reset'
            [[ "$action" != Reset ]] || "${__opts_ref[force]}" ||
                gst.crt "branch '$branch' is not an ancestor of" \
                    "commit '$latest_new'."$'\n'"hint: use --force to move" \
                    "the branch anyway."
        }
        git update-ref -m 'subtree split' \
            "refs/heads/$branch" "$latest_new" || exit
        gst.inf >&2 "$action branch '$branch'"
    }
    printf '%s\n' "$latest_new"
    exit 0
}

# Merge a commit into the subtree, squashed if asked to.
# $1: name of the options dict
# $2: commit
# $3 (optional): repository to fetch split commits from
gst.merge() {
    local -n __opts_ref="$1"
    shift
    [[ $# -ge 1 && $# -le 2 ]] || gst.crt "you must provide exactly" \
        "one revision, and optionally a repository. Got: '$*'"
    local rev='' repository="$2"
    rev=$(git rev-parse -q --verify "$1^{commit}") ||
        gst.crt "'$1' does not refer to a commit"
    gst.__ensure_clean

    # Squash the new commits after the last squash, and merge that instead
    local dir="${__opts_ref[dir]}" gpg_sign="${__opts_ref[gpg_sign]}"
    ! "${__opts_ref[squash]}" || {
        local first_split='' old='' sub='' new=''
        first_split="$(gst.__find_latest_squash "$dir" "$repository")" ||
            exit
        [[ -n "$first_split" ]] ||
            gst.crt "can't squash-merge: '$dir' was never added."
        read old sub <<<"$first_split"
        [[ "$sub" != "$rev" ]] || {
            gst.inf >&2 "Subtree is already at commit $rev."
            exit 0
        }
        new=$(gst.__new_squash_commit \
            "$dir" "$gpg_sign" "$old" "$sub" "$rev") || exit
        gst.dbg "New squash commit: $new"
        rev="$new"
    }

    ! "${__opts_ref[detached]}" || {
        gst.__merge_detached "${!__opts_ref}" "$rev"
        return
    }
    local -a options=(--no-ff "-Xsubtree=${__opts_ref[prefix]}")
    [[ -z "${__opts_ref[message]}" ]] ||
        options+=(--message="${__opts_ref[message]}")
    ! "${__opts_ref[edit]}" || options+=(--edit)
    "${__opts_ref[edit]}" || options+=(--no-edit)
    # shellcheck disable=SC2086 # split the option like the original
    git merge "${options[@]}" $gpg_sign "$rev"
}

# Merge a subtree commit without a merge commit: merge it with the split of
# HEAD, which shares its history, and commit the result with HEAD as the only
# parent. Leave conflicts to `git commit`, like `git merge --squash`.
# $1: name of the options dict
# $2: subtree commit
gst.__merge_detached() {
    gst.__assert test $# = 2
    local -n __opts_ref="$1"
    local dir="${__opts_ref[dir]}" rev="$2" ours='' tmp=''
    gst.__tmp_dir tmp
    ours=$(gst.split "$1" HEAD) || exit
    # Merge nothing that the subtree has already, like git merge
    ! git merge-base --is-ancestor "$rev" "$ours" || {
        gst.inf >&2 "Already up to date."
        return
    }

    # Merge the two histories of the subtree, without a working tree
    local status=0 merged='' entry=''
    local -a conflicts=()
    git merge-tree -z --write-tree "$ours" "$rev" >"$tmp/merge-tree" ||
        status=$?
    [[ $status -le 1 ]] || gst.crt "can't merge $rev into '$dir'"
    {
        read -r -d '' merged
        while read -r -d '' entry; do
            [[ -n "$entry" ]] || break
            conflicts+=("$entry")
        done
    } <"$tmp/merge-tree"

    # Put the result into the subtree, in a tree of HEAD
    local tree=''
    GIT_INDEX_FILE="$tmp/index" \
        git read-tree HEAD || exit
    GIT_INDEX_FILE="$tmp/index" \
        git --literal-pathspecs rm -r -q --cached -- "$dir" || exit
    GIT_INDEX_FILE="$tmp/index" \
        git read-tree --prefix="$dir/" "$merged" || exit
    tree=$(GIT_INDEX_FILE="$tmp/index" git write-tree) || exit
    local message="${__opts_ref[message]}"
    [[ -n "$message" ]] || message="Merge '$dir/' from commit '$rev'"
    # Rely on the merged subtree for objects. With conflicts, the user makes
    # the final one: rely on that of HEAD then, and record no tree.
    local carrier="$merged" sealed="$merged"
    [[ ${#conflicts[@]} -eq 0 ]] || {
        sealed=
        gst.__subtree_for_commit HEAD "$dir" carrier
    }
    gst.__write_pack_block "$rev" "$tmp/pack" "$carrier"
    # Leave the message of a merge with conflicts to git commit
    local comment="Enter the commit message for merging into '$dir/'. Lines"
    comment+=$' like this\nare left out, and an empty message aborts the'
    comment+=$' merge.\nThe trailers of git subtree are added below it.'
    ! "${__opts_ref[edit]}" || [[ ${#conflicts[@]} -ne 0 ]] ||
        gst.__edit_message "$message" "$comment" message
    gst.__write_detached_msg "$tmp/merge-message" \
        "$message" "$tmp/pack" "$dir" "$rev" "$sealed"
    git read-tree -m -u HEAD "$tree" || exit

    # Commit, or stage the conflicts and leave the message to git commit
    local commit=''
    # shellcheck disable=SC2086 # split the option like the original
    [[ ${#conflicts[@]} -ne 0 ]] || {
        commit=$(git commit-tree ${__opts_ref[gpg_sign]} \
            "$tree" -p HEAD -F "$tmp/merge-message") || exit
        git reset -q "$commit" || exit
        gst.inf >&2 "Merged '$rev' into '$dir'"
        return
    }
    # Remove the merged entries of the paths first, with a null object id
    local format='' null=''
    format=$(git rev-parse --show-object-format) || exit
    null=0000000000000000000000000000000000000000
    [[ "$format" != sha256 ]] || null+='000000000000000000000000'
    {
        for entry in "${conflicts[@]}"; do
            printf '0 %s\t%s\0' "$null" "$dir/${entry#*$'\t'}"
        done
        for entry in "${conflicts[@]}"; do
            printf '%s\t%s\0' "${entry%%$'\t'*}" "$dir/${entry#*$'\t'}"
        done
    } | git update-index -z --index-info || exit
    cp -- "$tmp/merge-message" "$(git rev-parse --git-path SQUASH_MSG)" ||
        exit
    gst.err "automatic merge failed; fix the conflicts in '$dir/', then" \
        "commit the result with 'git commit'."
    exit 1
}

# Restore the subtree commits that detached commits merged, from their
# messages, or print the pack of one.
# $1: name of the options dict
# ${@:2}: detached commits, by default those of HEAD (of the prefix if given)
gst.unpack() {
    local -n __opts_ref="$1"
    shift
    ! "${__opts_ref[stdout]}" || {
        [[ $# -eq 1 ]] || gst.crt "--stdout takes one commit"
        gst.__print_pack "$1" ||
            gst.crt "can't print the pack of '$1'"
        return
    }
    local -A virtual=()
    [[ $# -ne 0 ]] || gst.__find_virtual_parents "${__opts_ref[dir]}" HEAD \
        virtual
    local commit='' merged=''
    for commit in "$@"; do
        gst.__get_trailer "$commit" git-subtree-parent merged
        [[ -n "$merged" ]] || gst.crt "'$commit' isn't detached"
        commit=$(git rev-parse --verify "$commit^{commit}") || exit
        # shellcheck disable=SC2086 # split the list of commits
        gst.__check_object_ids "$commit" $merged
        # shellcheck disable=SC2034 # read through a nameref
        virtual["$commit"]="$merged"
    done
    gst.__restore_virtual_parents virtual
}

# Renew the pack and the recorded tree in the message of HEAD, if it is a
# detached commit whose subtree was changed on purpose, e.g. in a rebase or to
# resolve conflicts. Do nothing for other commits, for `git rebase --exec`.
# $1: name of the options dict
gst.seal() {
    [[ $# -eq 1 ]] || gst.crt "seal takes no arguments"
    local -n __opts_ref="$1"
    local merged='' dir='' recorded='' tree=''
    gst.__get_trailer HEAD git-subtree-parent merged
    [[ -n "$merged" ]] || {
        gst.inf "HEAD isn't a detached commit."
        return
    }
    [[ "$merged" != *' '* ]] || gst.crt "HEAD combines several detached commits"
    gst.__check_object_ids HEAD "$merged"
    gst.__get_trailer HEAD git-subtree-dir dir
    gst.__subtree_for_commit HEAD "$dir" tree
    [[ -n "$tree" ]] || gst.crt "'$dir' is not in HEAD"
    gst.__get_trailer HEAD git-subtree-tree recorded
    [[ "$recorded" != "$tree" ]] || {
        gst.inf "HEAD is sealed already."
        return
    }

    # Take the subtree commit from the old pack if it isn't here
    # shellcheck disable=SC2034 # read through a nameref
    local -A virtual=(["$(git rev-parse HEAD)"]="$merged")
    gst.__restore_virtual_parents virtual
    gst.__has_whole_trees "$merged" ||
        gst.crt "objects of $merged are missing; fetch it from the" \
            "subtree repository"

    # Put the new pack and tree into the message, and keep the rest of it
    local tmp='' line=''
    gst.__tmp_dir tmp
    gst.__split_message HEAD "$tmp"
    [[ -s "$tmp/after" ]] || gst.crt "HEAD carries no pack"
    gst.__write_pack_block "$merged" "$tmp/block" "$tree"
    {
        cat -- "$tmp/before" "$tmp/block"
        printf '\n'
        while IFS= read -r line; do
            [[ "$line" != git-subtree-tree:* ]] || continue
            printf '%s\n' "$line"
            [[ "$line" != git-subtree-parent:* ]] ||
                printf '%s\n' "git-subtree-tree: $tree"
        done <"$tmp/after"
    } >"$tmp/sealed" || gst.crt "can't write $tmp/sealed"
    # Change only the message: leave the index and the author as they are
    # shellcheck disable=SC2086 # split the option like the original
    git commit -q --amend --only --allow-empty --no-verify \
        --cleanup=verbatim ${__opts_ref[gpg_sign]} -F "$tmp/sealed" || exit
    gst.inf "Sealed HEAD with '$dir' at tree $tree."
}

# Remove the caches of split, of one subtree or all, with the refs whose
# reflogs keep their split commits from gc.
# $1: name of the options dict
gst.drop_cache() {
    local -n __opts_ref="$1"
    shift
    [[ $# -eq 0 ]] || gst.crt "drop-cache takes no arguments"
    local root='' dir="${__opts_ref[dir]}" cache='' cache_dir='' ref=''
    gst.__cache_root root
    # Find the caches of the subtree by the prefix that split saved. Take
    # those of older versions too, which lack it: they only cost a split.
    local -a caches=()
    for cache in "$root"/*/; do
        cache="${cache%/}"
        [[ -d "$cache" ]] || continue
        cache_dir="$dir"
        [[ ! -f "$cache/prefix" ]] || cache_dir="$(<"$cache/prefix")"
        [[ "$cache_dir" == "$dir" ]] || continue
        caches+=("${cache##*/}")
    done
    # Take all refs without a prefix, also those whose directory is gone
    [[ -n "$dir" ]] || {
        caches=()
        while read -r ref; do
            caches+=("${ref#refs/subtree-cache/}")
        done < <(git for-each-ref --format='%(refname)' refs/subtree-cache)
        rm -rf -- "${root:?}" || gst.crt "can't remove $root"
    }
    for cache in "${caches[@]}"; do
        rm -rf -- "${root:?}/${cache:?}" || gst.crt "can't remove $cache"
        git update-ref -d "refs/subtree-cache/$cache" || exit
        gst.inf "Dropped cache $cache"
    done
}

# Fetch a ref of a repository and merge it into the subtree.
# $1: name of the options dict
# $2: repository
# $3: ref
gst.pull() {
    [[ $# -eq 3 ]] || gst.crt "you must provide <repository> <ref>"
    local repository="$2" ref="$3"
    gst.__ensure_clean
    gst.__ensure_valid_ref_format "$ref"
    git fetch "$repository" "$ref" || exit
    gst.merge "$1" FETCH_HEAD "$repository"
}

# Split the subtree of a commit and push it to a branch of a repository.
# $1: name of the options dict
# $2: repository
# $3: refspec, as [+][<commit>:]<branch>, the commit HEAD by default
gst.push() {
    local -n __opts_ref="$1"
    [[ $# -eq 3 ]] ||
        gst.crt "you must provide <repository> <refspec>"
    local dir="${__opts_ref[dir]}"
    [[ -e "$dir" ]] ||
        gst.crt "'$dir' must already exist. Try 'git subtree add'."
    local repository="$2" refspec="${3#+}" remoteref=''
    local localrevname_presplit=HEAD localrev_presplit='' localrev=''
    # Take the commit before `:` in the refspec, HEAD without one
    remoteref="${refspec#*:}"
    [[ "$remoteref" == "$refspec" ]] ||
        localrevname_presplit="${refspec%%:*}"
    gst.__ensure_valid_ref_format "$remoteref"
    localrev_presplit=$(git rev-parse -q --verify \
        "$localrevname_presplit^{commit}") ||
        gst.crt "'$localrevname_presplit' does not refer to a commit"

    printf '%s\n' "git push using:  $repository $refspec"
    localrev=$(gst.split "$1" "$localrev_presplit" "$repository") || exit 1
    # Force the push with a `+` before the refspec, which the original took
    # but dropped
    local force=''
    [[ "$3" != +* ]] || force=+
    git push "$repository" "$force$localrev":"refs/heads/$remoteref"
}

gst.main "$@"
