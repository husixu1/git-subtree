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

gst.inf() { [[ -n "$log_quiet" ]] || printf '%s\n' "$*"; }
gst.wrn() { printf '%s\n' "$*" >&2; }
gst.err() { printf '%s\n' "$*" >&2; }
gst.crt() { gst.err "$@" && exit 1; }
gst.dbg() {
    [[ -z "$log_debug" ]] || printf '%*s%s\n' $((indent * 2)) '' "$*" >&2
}

# Stop if a command fails.
# $@: command
gst.__assert() { "$@" || gst.crt "fatal: assertion failed: $*"; }

# Show progress on stderr, unless --quiet is given. With --debug, add
# a prefix instead, so the progress stays apart from the debug lines.
# $@: message
gst.__progress() {
    [[ -z "$log_quiet" ]] || return 0
    [[ -n "$log_debug" ]] || {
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
    gst.crt "fatal: the '$1' flag does not make sense with 'git subtree $2'."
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
    spec+="--$nl"
    spec+="h,help!       show the help$nl"
    spec+="q,quiet!      quiet$nl"
    spec+="d,debug!      show debug messages$nl"
    spec+="P,prefix=     the name of the subdir to split out$nl"
    spec+=" options for 'split' (also: 'push')$nl"
    spec+="annotate=     add a prefix to commit message of new commits$nl"
    spec+="b,branch!=    create a new branch from the split subtree$nl"
    spec+="cache         use the cache of earlier splits (default)$nl"
    spec+="ignore-joins  ignore prior --rejoin commits$nl"
    spec+="onto=         try connecting new tree to an existing one$nl"
    spec+="rejoin        merge the new branch back into HEAD$nl"
    spec+=" options for 'add' and 'merge' (also: 'pull', 'split --rejoin',"
    spec+=" and 'push --rejoin')$nl"
    spec+="squash        merge subtree changes as a single commit$nl"
    spec+="m,message!=   use the given message as the commit message for the"
    spec+=" merge commit$nl"
    spec+="S,gpg-sign?key-id   GPG-sign commits. The keyid argument is optional"
    spec+=" and defaults to the committer identity$nl"
    [[ $# -ne 0 ]] || set -- -h
    local set_args=''
    set_args="$(printf '%s\n' "$spec" |
        git rev-parse --parseopt --stuck-long -- "$@" || echo exit $?)"
    eval "$set_args"
    __res_ref=("$@")
}

# Read the options and the command from the normalized arguments. Read the cmd
# and --rejoin first, which decide the options allowed, for clearer errs.
# $1: Name of the result dict holding the args: the command, rejoin, and the
#   number of args up to and with the command (count). [quiet, debug, prefix,
#   branch, onto, ignore_joins, no_cache, annotate, squash, message, gpg_sign]
# ${@:2}: normalized arguments
gst.parse_args() {
    local -n __dic_ref="$1"
    shift
    local opt='' allow_split='' allow_addmerge='' rejoin='' count=0
    for opt in "$@"; do
        case "$opt" in
        --rejoin) rejoin=1 ;;
        --no-rejoin) rejoin= ;;
        --) break ;;
        esac
        count=$((count + 1))
    done
    local command="${*:count+2:1}"
    # shellcheck disable=SC2034 # read by gst.__set_option
    case "$command" in
    add | merge | pull) allow_addmerge=1 ;;
    # With --rejoin, they also add or merge
    split | push) allow_split=1 && allow_addmerge=$rejoin ;;
    *) gst.crt "fatal: unknown command '$command'" ;;
    esac
    __dic_ref=([command]="$command" [rejoin]="$rejoin" [count]=$((count + 2)))

    # Set an option, if the command takes it, else stop. Only while parsing.
    # $1: commands that take it: split, addmerge, or all
    # $2 (optional): key of the option
    # $3 (optional): its value
    gst.__set_option() {
        local allowed="allow_$1"
        [[ "$1" == all || -n "${!allowed}" ]] ||
            gst.__die_incompatible_opt "$opt" "$command"
        [[ -z "$2" ]] || __dic_ref["$2"]="$3"
    }
    for opt in "${@:1:count}"; do
        case "$opt" in
        --quiet) gst.__set_option all quiet 1 ;;
        --debug) gst.__set_option all debug 1 ;;
        --prefix=*) gst.__set_option all prefix "${opt#*=}" ;;
        --no-prefix) gst.__set_option all prefix ;;
        --annotate=*) gst.__set_option split annotate "${opt#*=}" ;;
        --no-annotate) gst.__set_option split annotate ;;
        --branch=*) gst.__set_option split branch "${opt#*=}" ;;
        --onto=*) gst.__set_option split onto "${opt#*=}" ;;
        --no-onto) gst.__set_option split onto ;;
        --rejoin | --no-rejoin) gst.__set_option split ;;
        --ignore-joins) gst.__set_option split ignore_joins 1 ;;
        --no-ignore-joins) gst.__set_option split ignore_joins ;;
        --cache) gst.__set_option split no_cache ;;
        --no-cache) gst.__set_option split no_cache 1 ;;
        --message=*) gst.__set_option addmerge message "${opt#*=}" ;;
        --squash) gst.__set_option addmerge squash 1 ;;
        --no-squash) gst.__set_option addmerge squash ;;
        --gpg-sign=* | --gpg-sign | --no-gpg-sign)
            gst.__set_option all gpg_sign "$opt"
            ;;
        *) gst.crt "fatal: unexpected option: $opt" ;;
        esac
    done
    unset -f gst.__set_option
}

# Parse the options and run the command.
# $@: arguments of `git subtree`
gst.main() {
    gst.__check_installation
    indent=0
    local -a args=()
    gst.__normalize_args args "$@"
    # shellcheck source=/dev/null
    source git-sh-setup
    require_work_tree
    local -A opts=()
    gst.parse_args opts "${args[@]}"
    log_quiet="${opts[quiet]}"
    log_debug="${opts[debug]}"

    # Check the prefix: split checks it later against the commit
    local prefix="${opts[prefix]}"
    [[ -n "$prefix" ]] ||
        gst.crt "fatal: you must provide the --prefix option."
    case "${opts[command]}" in
    add) [[ ! -e "$prefix" ]] ||
        gst.crt "fatal: prefix '$prefix' already exists." ;;
    split) ;;
    *) [[ -e "$prefix" ]] ||
        gst.crt "fatal: '$prefix' does not exist; use 'git subtree add'" ;;
    esac

    # Drop a slash at the end of the prefix
    opts[dir]="$(dirname "$prefix/.")"
    gst.dbg "command: {${opts[command]}}"
    gst.dbg "quiet: {${opts[quiet]}}"
    gst.dbg "dir: {${opts[dir]}}"
    gst.dbg "opts: {${args[*]:opts[count]}}"
    gst.dbg "gpg-sign: {${opts[gpg_sign]}}"
    gst.dbg
    "gst.${opts[command]}" opts "${args[@]:opts[count]}"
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
    options_key=$(printf '%s\n' 2 "${__opts_ref[dir]}" \
        "${__opts_ref[annotate]}" "${__opts_ref[gpg_sign]}" "$onto" \
        "${__opts_ref[ignore_joins]}" | git hash-object --stdin) || exit $?
    for oldrev in "${!split_cache[@]}"; do
        entries+="$oldrev ${split_cache[$oldrev]}"$'\n'
    done
    entries_key=$(sort <<<"$entries" | git hash-object --stdin) || exit $?
    __res_ref="$GIT_DIR/subtree-cache/$options_key-$entries_key"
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
    local line='' oldrev='' newrev='' type=''
    mapfile -t lines <"$1/map"
    [[ ! -f "$1/tips" ]] || mapfile -t saved_tips <"$1/tips"

    local -a notree=()
    [[ ! -f "$1/notree" ]] || mapfile -t notree <"$1/notree"

    # Ask git once which of the commits, split commits and tips exist
    local -A exists=()
    while read -r line type; do
        [[ "$type" == missing ]] || exists["$line"]=1
    done < <(printf '%s\n' "${lines[@]%% *}" "${lines[@]#* }" \
        "${notree[@]}" "${saved_tips[@]}" |
        git cat-file --batch-check='%(objectname) %(objecttype)')

    for line in "${lines[@]}"; do
        read -r oldrev newrev <<<"$line"
        [[ -n "${exists[$oldrev]}" && -n "${exists[$newrev]}" ]] || continue
        [[ -n "${split_cache[$oldrev]}" ]] || split_cache["$oldrev"]="$newrev"
    done
    for line in "${notree[@]}"; do
        [[ -z "${exists[$line]}" ]] || split_notree["$line"]=1
    done
    for line in "${saved_tips[@]}"; do
        [[ -z "${exists[$line]}" ]] || __res_ref+=("$line")
    done
}

# Save the cache for the next split, with the commit split now as a tip, and
# keep its split commit from git's gc with a ref. Keep only the tips that
# exclude more: not those in the history of others, nor those on no branch.
# $1: directory of the cache
# $2: commit split now
# $3: its split commit
# ${@:4}: commits split before
gst.__cache_save() {
    mkdir -p "$1" || gst.crt "fatal: can't create new cachedir: $1"
    local oldrev='' tip='' reached=''
    local -a tips=()
    mapfile -t tips < <(git merge-base --independent "$2" "${@:4}") || exit $?
    # Write each file whole, then move it in place
    for oldrev in "${!split_cache[@]}"; do
        [[ "$oldrev" == latest_* ]] ||
            printf '%s %s\n' "$oldrev" "${split_cache[$oldrev]}"
    done >"$1/map.$$" || gst.crt "fatal: can't write the cache: $1"
    for oldrev in "${!split_notree[@]}"; do
        printf '%s\n' "$oldrev"
    done >"$1/notree.$$" || gst.crt "fatal: can't write the cache: $1"
    for tip in "${tips[@]}"; do
        reached=x
        [[ "$tip" == "$2" ]] ||
            reached=$(git for-each-ref --count=1 --contains="$tip" \
                --format=x refs/heads refs/remotes refs/tags) || exit $?
        [[ -z "$reached" ]] || printf '%s\n' "$tip"
    done >"$1/tips.$$" || gst.crt "fatal: can't write the cache: $1"
    mv -f "$1/map.$$" "$1/map" || gst.crt "fatal: can't write the cache: $1"
    mv -f "$1/notree.$$" "$1/notree" ||
        gst.crt "fatal: can't write the cache: $1"
    mv -f "$1/tips.$$" "$1/tips" || gst.crt "fatal: can't write the cache: $1"
    git update-ref -m 'subtree split cache' \
        "refs/subtree-cache/${1##*/}" "$3" || exit $?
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
        rm -rf -- "$cache" || gst.crt "fatal: can't remove the cache: $cache"
        git update-ref -d "refs/subtree-cache/${cache##*/}" || exit $?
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
        [[ -z "${split_notree[$miss]}" ]] || continue
        gst.dbg "incorrect order: $miss"
        gst.__process_split_commit "$1" "$miss" ""
    done
}

# Note that a commit has no subtree.
# $1: commit
gst.__set_notree() {
    gst.__assert test $# = 1
    split_notree["$1"]=1
}

# Cache the split commit of a commit. Only latest_old and latest_new may be
# set again.
# $1: commit, or latest_old or latest_new
# $2: commit of the split history
gst.__cache_set() {
    gst.__assert test $# = 2
    [[ "$1" == latest_old || "$1" == latest_new ||
        -z "${split_cache[$1]}" ]] ||
        gst.crt "fatal: cache for $1 already exists!"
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
    message="fatal: could not rev-parse split hash $split from commit $commit"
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
    # Read the commits of the subtree, newest first, between START and END
    # lines: the commit, then the trailers of its message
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
                    sq=$(git rev-parse --verify "$sq^2") || gst.crt
                gst.dbg "Squash found: $sq $sub"
                printf '%s %s\n' "$sq" "$sub"
                break
            }
            sq=
            main=
            sub=
            ;;
        esac
    done < <(git log --grep="^git-subtree-dir: $dir/*\$" --no-show-signature \
        --pretty=format:'START %H%n%s%n%n%b%nEND%n' HEAD) || exit $?
}

# Cache the splits and squashes that earlier runs made, and find the
# commits before them, to leave those out of rev-list.
# $1: directory of the subtree
# $2: commit to look from
# $3: repository to fetch split commits from, may be empty
# $4: non-empty to take only adds, for --ignore-joins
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
    [[ -z "$4" ]] || grep_format="^Add '$dir/' from commit '"
    # Read the commits like gst.__find_latest_squash, but all of them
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
    done < <(git log --grep="$grep_format" --no-show-signature \
        --pretty=format:'START %H%n%s%n%n%b%nEND%n' "$rev") || exit $?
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
        "${__opts_ref[gpg_sign]}" < <(git log -1 --no-show-signature \
            --pretty=format:'%an%n%ae%n%aD%n%cn%n%ce%n%cD%n%B' "$2")) ||
        gst.crt "fatal: can't copy commit $2"
}

# Commit a tree with the author, committer and message that stdin gives, as
# `git log` prints them, and print the commit. Set git's variables in a
# subshell.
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

# Print the message of a commit that adds the subtree. A rejoin message has
# the trailers already.
# $1: directory of the subtree
# $2: commit of the main history
# $3: commit of the subtree
# $4: message, may be empty for the default
# $5: non-empty for the add of a rejoin
gst.__add_msg() {
    gst.__assert test $# = 5
    local dir="$1" latest_old="$2" latest_new="$3" commit_message="$4"
    [[ -n "$commit_message" ]] ||
        commit_message="Add '$dir/' from commit '$latest_new'"
    [[ -z "$5" ]] || {
        printf '%s\n' "$commit_message"
        return
    }
    printf '%s\n' "$commit_message" '' "git-subtree-dir: $dir" \
        "git-subtree-mainline: $latest_old" "git-subtree-split: $latest_new"
}

# Print the message of a squashed add.
# $1: commit
# $2: directory of the subtree
# $3: message, may be empty for the default
gst.__add_squashed_msg() {
    gst.__assert test $# = 3
    [[ -z "$3" ]] || {
        printf '%s\n' "$3"
        return
    }
    printf '%s\n' "Merge commit '$1' as '$2'"
}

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
    __res_ref=$(git rev-parse --verify "$1^{tree}") || exit $?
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
            gst.crt "fatal: tree entry is of type $type, expected tree or" \
                "commit"
            ;;
        esac
    done < <(git ls-tree "$1" -- "$2") || exit $?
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
            git commit-tree $2 "$tree" -p "$old" || exit $?
        return
    }
    # shellcheck disable=SC2086 # split the option like the original
    gst.__squash_msg "$dir" "" "$newsub" |
        git commit-tree $2 "$tree" || exit $?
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
    local parent='' ptree='' identical='' nonidentical='' copycommit=''
    local mergebase='' gp='' is_new='' p=''
    # shellcheck disable=SC2206 # split the list like the original
    local -a newparent_list=($4)
    local -a gotparents=()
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
                    copycommit=1
            }
        }
        [[ "$ptree" == "$3" ]] || nonidentical="$parent"

        # Sometimes both old parents map to the same new one: take it once
        is_new=1
        for gp in "${gotparents[@]}"; do
            [[ "$gp" != "$parent" ]] || {
                is_new=
                break
            }
        done
        [[ -z "$is_new" ]] || {
            gotparents+=("$parent")
            p="$p -p $parent"
        }
    done

    # Keep the history along the other branch
    local extras=''
    [[ -z "$identical" || -z "$nonidentical" ]] || {
        extras=$(git rev-list --count "$identical..$nonidentical")
        [[ "$extras" -eq 0 ]] || copycommit=1
    }
    [[ -z "$identical" || -n "$copycommit" ]] || {
        __res_ref="$identical"
        return
    }
    gst.__copy_commit "$1" "$2" "$3" "$p" "$5"
}

# Stop if the working tree or the index has changes.
gst.__ensure_clean() {
    gst.__assert test $# = 0
    git diff-index HEAD --exit-code --quiet 2>&1 ||
        gst.crt "fatal: working tree has modifications.  Cannot add."
    git diff-index --cached HEAD --exit-code --quiet 2>&1 ||
        gst.crt "fatal: index has modifications.  Cannot add."
}

# Stop if a name can't be a branch.
# $1: name
gst.__ensure_valid_ref_format() {
    gst.__assert test $# = 1
    git check-ref-format "refs/heads/$1" ||
        gst.crt "fatal: '$1' does not look like a ref"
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
        gst.inf >&2 "fatal: parameters were '$*'"
        gst.crt "Provide either a commit or a repository and commit."
    }
    # Option 1: add a single commit in this repository (gst add <ref>)
    [[ $# -ne 1 ]] || {
        git rev-parse -q --verify "$1^{commit}" >/dev/null ||
            gst.crt "fatal: '$1' does not refer to a commit"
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
    git fetch "${@:2}" || exit $?
    gst.__add_commit "$1" FETCH_HEAD
}

# Add a commit as the subtree, merged or squashed.
# $1: name of the options dict
# $2: commit, checked by gst.add
gst.__add_commit() {
    gst.__assert test $# = 2
    local -n __opts_ref="$1"
    local dir="${__opts_ref[dir]}" rev=''
    rev=$(git rev-parse --verify "$2^{commit}") || exit $?

    # Put the subtree into the index, and write the tree of the merge
    gst.dbg "Adding $dir as '$rev'..."
    # Read the tree only for a genuine add, not the one of a rejoin
    [[ -n "${__opts_ref[rejoin]}" ]] ||
        git read-tree --prefix="$dir" "$rev" || exit $?
    git checkout -- "$dir" || exit $?
    local tree=''
    tree=$(git write-tree) || exit $?

    # Merge with HEAD, unless it is the commit itself
    local headrev=''
    local -a headp=()
    headrev=$(git rev-parse --verify HEAD) || exit $?
    [[ -z "$headrev" || "$headrev" == "$rev" ]] || headp=(-p "$headrev")

    # Commit with a squash of the subtree as the second parent, or with the
    # commit itself
    local commit='' gpg_sign="${__opts_ref[gpg_sign]}"
    # shellcheck disable=SC2086 # split the option like the original
    [[ -z "${__opts_ref[squash]}" ]] || {
        rev=$(gst.__new_squash_commit "$dir" "$gpg_sign" "" "" "$rev") ||
            exit $?
        commit=$(gst.__add_squashed_msg "$rev" "$dir" "${__opts_ref[message]}" |
            git commit-tree $gpg_sign "$tree" "${headp[@]}" -p "$rev") ||
            exit $?
    }
    # shellcheck disable=SC2086 # split the option like the original
    [[ -n "${__opts_ref[squash]}" ]] || {
        local revp=''
        revp=$(peel_committish "$rev") || exit $?
        commit=$(gst.__add_msg "$dir" "$headrev" "$rev" \
            "${__opts_ref[message]}" "${__opts_ref[rejoin]}" |
            git commit-tree $gpg_sign "$tree" "${headp[@]}" -p "$revp") ||
            exit $?
    }
    git reset "$commit" || exit $?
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
    [[ $# -le 2 ]] || gst.crt "fatal: you must provide exactly one revision," \
        "and optionally a repository.  Got: '$*'"
    local rev=''
    [[ $# -ne 0 ]] || rev=$(git rev-parse HEAD)
    [[ $# -eq 0 ]] || rev=$(git rev-parse -q --verify "$1^{commit}") ||
        gst.crt "fatal: '$1' does not refer to a commit"
    git cat-file -e "$rev:$dir" 2>/dev/null ||
        gst.crt "fatal: '$dir' does not exist; use 'git subtree add'"
    local repository=''
    [[ $# -ne 2 ]] || repository="$2"
    [[ -z "${__opts_ref[rejoin]}" ]] || gst.__ensure_clean

    gst.dbg "Splitting $dir..."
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
        done < <(git rev-list $onto) || exit $?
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
    gst.dbg "Using cachedir: $cachedir" >&2
    [[ -z "${__opts_ref[no_cache]}" ]] || rm -rf -- "$cachedir" ||
        gst.crt "fatal: can't delete old cachedir: $cachedir"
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
    revmax=${#lines[@]}
    for line in "${lines[@]}"; do
        read commit parents <<<"$line"
        gst.__process_split_commit "$options" "$commit" "$parents"
    done || exit $?
    # Split the commit itself if an earlier split left it out
    [[ -n "${split_cache[$rev]}" || -n "${split_notree[$rev]}" ]] ||
        gst.__process_split_commit "$options" "$rev" \
            "$(git rev-parse "$rev^@")"

    # Take the split commit of the commit, which the last one processed
    # has, unless the cache had it
    local latest_new="${split_cache[latest_new]}" latest_old="$rev"
    [[ -n "${split_notree[$rev]}" ]] || latest_new="${split_cache[$rev]}"
    [[ -z "${split_notree[$rev]}" ]] ||
        latest_old="${split_cache[latest_old]}"
    [[ -n "$latest_new" ]] || gst.crt "fatal: no new revisions were found"
    gst.__cache_save "$cachedir" "$rev" "$latest_new" "${tips[@]}"
    gst.__cache_prune "$cachedir"

    # Merge the split history back, as an add the first time, with the
    # message of a rejoin
    [[ -z "${__opts_ref[rejoin]}" ]] || {
        gst.dbg "Merging split branch into HEAD..."
        __opts_ref[message]="$(gst.__rejoin_msg "$dir" "$latest_old" \
            "$latest_new" "${__opts_ref[message]}")" || exit $?
        # Run it in a subshell like the original: its errors only stop it
        local squash=''
        squash="$(gst.__find_latest_squash "$dir")"
        [[ -n "$squash" ]] || gst.add "$options" "$latest_new" >&2 || exit $?
        [[ -z "$squash" ]] || gst.merge "$options" "$latest_new" >&2 ||
            exit $?
    }
    # Create or move the branch, only along its own history
    local branch="${__opts_ref[branch]}"
    [[ -z "$branch" ]] || {
        local action='Created'
        ! gst.__rev_exists "refs/heads/$branch" || {
            git merge-base --is-ancestor "$branch" "$latest_new" ||
                gst.crt "fatal: branch '$branch' is not an ancestor of" \
                    "commit '$latest_new'."
            action='Updated'
        }
        git update-ref -m 'subtree split' "refs/heads/$branch" \
            "$latest_new" || exit $?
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
    [[ $# -ge 1 && $# -le 2 ]] || gst.crt "fatal: you must provide exactly" \
        "one revision, and optionally a repository. Got: '$*'"
    local rev='' repository=''
    rev=$(git rev-parse -q --verify "$1^{commit}") ||
        gst.crt "fatal: '$1' does not refer to a commit"
    [[ $# -ne 2 ]] || repository="$2"
    gst.__ensure_clean

    # Squash the new commits after the last squash, and merge that instead
    local dir="${__opts_ref[dir]}" gpg_sign="${__opts_ref[gpg_sign]}"
    [[ -z "${__opts_ref[squash]}" ]] || {
        local first_split='' old='' sub='' new=''
        first_split="$(gst.__find_latest_squash "$dir" "$repository")" ||
            exit $?
        [[ -n "$first_split" ]] ||
            gst.crt "fatal: can't squash-merge: '$dir' was never added."
        read old sub <<<"$first_split"
        [[ "$sub" != "$rev" ]] || {
            gst.inf >&2 "Subtree is already at commit $rev."
            exit 0
        }
        new=$(gst.__new_squash_commit "$dir" "$gpg_sign" "$old" "$sub" \
            "$rev") || exit $?
        gst.dbg "New squash commit: $new"
        rev="$new"
    }

    # shellcheck disable=SC2086 # split the option like the original
    [[ -z "${__opts_ref[message]}" ]] || {
        git merge --no-ff -Xsubtree="${__opts_ref[prefix]}" \
            --message="${__opts_ref[message]}" $gpg_sign "$rev"
        return
    }
    # shellcheck disable=SC2086 # split the option like the original
    git merge --no-ff -Xsubtree="${__opts_ref[prefix]}" $gpg_sign "$rev"
}

# Fetch a ref of a repository and merge it into the subtree.
# $1: name of the options dict
# $2: repository
# $3: ref
gst.pull() {
    [[ $# -eq 3 ]] || gst.crt "fatal: you must provide <repository> <ref>"
    local repository="$2" ref="$3"
    gst.__ensure_clean
    gst.__ensure_valid_ref_format "$ref"
    git fetch "$repository" "$ref" || exit $?
    gst.merge "$1" FETCH_HEAD "$repository"
}

# Split the subtree of a commit and push it to a branch of a repository.
# $1: name of the options dict
# $2: repository
# $3: refspec, as [+][<commit>:]<branch>, the commit HEAD by default
gst.push() {
    local -n __opts_ref="$1"
    [[ $# -eq 3 ]] ||
        gst.crt "fatal: you must provide <repository> <refspec>"
    local dir="${__opts_ref[dir]}"
    [[ -e "$dir" ]] ||
        gst.crt "fatal: '$dir' must already exist. Try 'git subtree add'."
    local repository="$2" refspec="${3#+}" remoteref=''
    local localrevname_presplit=HEAD localrev_presplit='' localrev=''
    # Take the commit before `:` in the refspec, HEAD without one
    remoteref="${refspec#*:}"
    [[ "$remoteref" == "$refspec" ]] ||
        localrevname_presplit="${refspec%%:*}"
    gst.__ensure_valid_ref_format "$remoteref"
    localrev_presplit=$(git rev-parse -q --verify \
        "$localrevname_presplit^{commit}") ||
        gst.crt "fatal: '$localrevname_presplit' does not refer to a commit"

    printf '%s\n' "git push using:  $repository $refspec"
    localrev=$(gst.split "$1" "$localrev_presplit" "$repository") ||
        gst.crt
    git push "$repository" "$localrev":"refs/heads/$remoteref"
}

gst.main "$@"
