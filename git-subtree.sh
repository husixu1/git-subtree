#!/bin/bash
#
# git-subtree.sh: split/join git repositories in subdirectories of this one
#
# Copyright (C) 2009 Avery Pennarun <apenwarr@gmail.com>
#
# Read lines like the original does: `read` without -r, where a backslash
# escapes the next character. Functions without arguments assert that.
# shellcheck disable=SC2162,SC2119,SC2120

# Stop unless git runs this script from its exec path, where git-sh-setup is,
# with the exit status 126.
gst.__check_installation() {
    local ok=false basename="${0##*[/\\]}"
    # Accept an exec path that leads PATH, as git puts it there, or is the
    # same directory as the first of PATH
    [[ -z "$GIT_EXEC_PATH" || ! -f "$GIT_EXEC_PATH/git-sh-setup" ]] || {
        [[ "${PATH#"${GIT_EXEC_PATH}:"}" == "$PATH" ]] || ok=true
        [[ ! "$GIT_EXEC_PATH" -ef "${PATH%%:*}" ]] 2>/dev/null || ok=true
    }
    ! "$ok" || return 0
    printf >&2 '%s\n' 'It looks like either your git installation or your' \
        'git-subtree installation is broken.' '' 'Tips:' \
        " - If \`git --exec-path\` does not print the correct path to" \
        '   your git install directory, then set the GIT_EXEC_PATH' \
        '   environment variable to the correct directory.' \
        " - Make sure that your \`$basename\` file is either in your" \
        "   PATH or in your git exec path (\`$(git --exec-path)\`)." \
        " - You should run git-subtree as \`git ${basename#git-}\`," \
        "   not as \`$basename\`."
    exit 126
}

# Log =========================================================================

gst.inf() { [[ -n "$arg_quiet" ]] || printf '%s\n' "$*"; }
gst.wrn() { printf '%s\n' "$*" >&2; }
gst.err() { printf '%s\n' "$*" >&2; }
gst.crt() { gst.err "$@" && exit 1; }
gst.dbg() { [[ -z "$arg_debug" ]] || printf '%*s%s\n' $((indent * 2)) '' "$*" >&2; }

# Stop if a command fails.
# $@: command
gst.__assert() { "$@" || gst.crt "fatal: assertion failed: $*"; }

# Show progress on stderr, unless --quiet is given. Without --debug, keep
# rewriting one line with `\r`, which only works on a terminal. With it, add
# a prefix instead, so the progress stays apart from the debug lines.
# $@: message
gst.__progress() {
    [[ -z "$arg_quiet" ]] || return 0
    [[ -n "$arg_debug" ]] || {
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

# Parse the options and run the command.
# $@: arguments of `git subtree`
gst.main() {
    gst.__check_installation
    indent=0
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
    # Let git's parser normalize the arguments: it prints `set -- <args>`, or
    # the usage and an `exit`, for eval
    [[ $# -ne 0 ]] || set -- -h
    local set_args=''
    set_args="$(printf '%s\n' "$spec" |
        git rev-parse --parseopt --stuck-long -- "$@" || echo exit $?)"
    eval "$set_args"
    # shellcheck source=/dev/null
    source git-sh-setup
    require_work_tree

    # Find the command and --rejoin first, for clearer errors below. Note
    # the options that each command takes.
    local opt='' allow_split='' allow_addmerge=''
    arg_split_rejoin=
    while [[ $# -gt 0 ]]; do
        opt="$1"
        shift
        case "$opt" in
        --rejoin) arg_split_rejoin=1 ;;
        --no-rejoin) arg_split_rejoin= ;;
        --) break ;;
        esac
    done
    arg_command=$1
    # shellcheck disable=SC2034 # read by gst.__set_option
    case "$arg_command" in
    add | merge | pull) allow_addmerge=1 ;;
    # With --rejoin, they also add or merge
    split | push) allow_split=1 && allow_addmerge=$arg_split_rejoin ;;
    *) gst.crt "fatal: unknown command '$arg_command'" ;;
    esac
    # Parse the options again, for real
    eval "$set_args"

    # Set an option, if the command takes it, else stop. Only while parsing.
    # $1: commands that take it: split, addmerge, or all
    # $2 (optional): name of the variable of the option
    # $3 (optional): its value
    gst.__set_option() {
        local allowed="allow_$1"
        [[ "$1" == all || -n "${!allowed}" ]] ||
            gst.__die_incompatible_opt "$opt" "$arg_command"
        [[ -z "$2" ]] || printf -v "$2" '%s' "$3"
    }

    arg_quiet=
    arg_debug=
    arg_prefix=
    arg_split_branch=
    arg_split_onto=
    arg_split_ignore_joins=
    arg_split_annotate=
    arg_addmerge_squash=
    arg_addmerge_message=
    arg_gpg_sign=
    while [[ $# -gt 0 ]]; do
        opt="$1"
        shift
        case "$opt" in
        --quiet) gst.__set_option all arg_quiet 1 ;;
        --debug) gst.__set_option all arg_debug 1 ;;
        --prefix=*) gst.__set_option all arg_prefix "${opt#*=}" ;;
        --no-prefix) gst.__set_option all arg_prefix ;;
        --annotate=*) gst.__set_option split arg_split_annotate "${opt#*=}" ;;
        --no-annotate) gst.__set_option split arg_split_annotate ;;
        --branch=*) gst.__set_option split arg_split_branch "${opt#*=}" ;;
        --onto=*) gst.__set_option split arg_split_onto "${opt#*=}" ;;
        --no-onto) gst.__set_option split arg_split_onto ;;
        --rejoin | --no-rejoin) gst.__set_option split ;;
        --ignore-joins) gst.__set_option split arg_split_ignore_joins 1 ;;
        --no-ignore-joins) gst.__set_option split arg_split_ignore_joins ;;
        --message=*)
            gst.__set_option addmerge arg_addmerge_message "${opt#*=}"
            ;;
        --squash) gst.__set_option addmerge arg_addmerge_squash 1 ;;
        --no-squash) gst.__set_option addmerge arg_addmerge_squash ;;
        --gpg-sign=* | --gpg-sign | --no-gpg-sign)
            gst.__set_option all arg_gpg_sign "$opt"
            ;;
        --) break ;;
        *) gst.crt "fatal: unexpected option: $opt" ;;
        esac
    done
    shift
    unset -f gst.__set_option

    # Check the prefix: split checks it later against the commit
    [[ -n "$arg_prefix" ]] ||
        gst.crt "fatal: you must provide the --prefix option."
    case "$arg_command" in
    add) [[ ! -e "$arg_prefix" ]] ||
        gst.crt "fatal: prefix '$arg_prefix' already exists." ;;
    split) ;;
    *) [[ -e "$arg_prefix" ]] ||
        gst.crt "fatal: '$arg_prefix' does not exist; use 'git subtree add'" ;;
    esac

    # Drop a slash at the end of the prefix
    dir="$(dirname "$arg_prefix/.")"
    gst.dbg "command: {$arg_command}"
    gst.dbg "quiet: {$arg_quiet}"
    gst.dbg "dir: {$dir}"
    gst.dbg "opts: {$*}"
    gst.dbg "gpg-sign: {$arg_gpg_sign}"
    gst.dbg
    "gst.$arg_command" "$@"
}

# Helpers =====================================================================

# Make an empty cache for this process, which maps commits of the main
# history to commits of the split one.
gst.__cache_setup() {
    gst.__assert test $# = 0
    cachedir="$GIT_DIR/subtree-cache/$$"
    rm -rf "$cachedir" || gst.crt "fatal: can't delete old cachedir: $cachedir"
    mkdir -p "$cachedir" ||
        gst.crt "fatal: can't create new cachedir: $cachedir"
    mkdir -p "$cachedir/notree" ||
        gst.crt "fatal: can't create new cachedir: $cachedir/notree"
    gst.dbg "Using cachedir: $cachedir" >&2
}

# Print the cached commits of those that the cache knows.
# $@: commits
gst.__cache_get() {
    local oldrev='' newrev=''
    for oldrev in "$@"; do
        [[ -r "$cachedir/$oldrev" ]] || continue
        read newrev <"$cachedir/$oldrev"
        printf '%s\n' "$newrev"
    done
}

# Print the commits that the cache doesn't know.
# $@: commits
gst.__cache_miss() {
    local oldrev=''
    for oldrev in "$@"; do
        [[ -r "$cachedir/$oldrev" ]] || printf '%s\n' "$oldrev"
    done
}

# Process the parents that come later in the history than their child.
# $@: parents
gst.__check_parents() {
    local miss=''
    local -a missed=()
    mapfile -t missed < <(gst.__cache_miss "$@")
    local indent=$((indent + 1))
    for miss in "${missed[@]}"; do
        [[ ! -r "$cachedir/notree/$miss" ]] || continue
        gst.dbg "incorrect order: $miss"
        gst.__process_split_commit "$miss" ""
    done
}

# Note that a commit has no subtree.
# $1: commit
gst.__set_notree() {
    gst.__assert test $# = 1
    printf '1\n' >"$cachedir/notree/$1"
}

# Cache the split commit of a commit. Only latest_old and latest_new may be
# set again.
# $1: commit, or latest_old or latest_new
# $2: commit of the split history
gst.__cache_set() {
    gst.__assert test $# = 2
    local oldrev="$1" newrev="$2"
    [[ "$oldrev" == latest_old || "$oldrev" == latest_new ||
        ! -e "$cachedir/$oldrev" ]] ||
        gst.crt "fatal: cache for $oldrev already exists!"
    printf '%s\n' "$newrev" >"$cachedir/$oldrev"
}

# Check that a revision exists.
# $1: revision
gst.__rev_exists() {
    gst.__assert test $# = 1
    git rev-parse "$1" >/dev/null 2>&1
}

# Print the parent of a commit to leave it out of rev-list. Print nothing
# without a parent: rev-list won't list it anyway.
# $1: commit
gst.__try_remove_previous() {
    gst.__assert test $# = 1
    ! gst.__rev_exists "$1^" || printf '%s\n' "^$1^"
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
        git fetch "$repository" "$split"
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

# Cache the splits and squashes that earlier runs made, and print the
# commits before them, to leave those out of rev-list.
# $1: directory of the subtree
# $2: commit to look from
# $3 (optional): repository to fetch split commits from
gst.__find_existing_splits() {
    gst.__assert test $# -ge 2
    gst.__assert test $# -le 3
    gst.dbg "Looking for prior splits..."
    local indent=$((indent + 1))
    local dir="$1" rev="$2" repository="$3"
    local sq='' main='' sub='' a='' b='' junk=''
    local grep_format="^git-subtree-dir: $dir/*\$"
    [[ -z "$arg_split_ignore_joins" ]] ||
        grep_format="^Add '$dir/' from commit '"
    # Read the commits like gst.__find_latest_squash, but all of them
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
                gst.__try_remove_previous "$main"
                gst.__try_remove_previous "$sub"
            }
            main=
            sub=
            ;;
        esac
    done < <(git log --grep="$grep_format" --no-show-signature \
        --pretty=format:'START %H%n%s%n%n%b%nEND%n' "$rev") || exit $?
}

# Copy a commit onto another tree, with the author, committer and message of
# the original, and print the copy. Set the variables of git in a subshell.
# $1: commit
# $2: tree
# $3: options for the parents, as ` -p <commit>` each
gst.__copy_commit() {
    gst.__assert test $# = 3
    gst.dbg copy_commit "{$1}" "{$2}" "{$3}"
    (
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
            printf '%s' "$arg_split_annotate"
            cat
        } | git commit-tree $arg_gpg_sign "$2" $3
    ) < <(git log -1 --no-show-signature \
        --pretty=format:'%an%n%ae%n%aD%n%cn%n%ce%n%cD%n%B' "$1") ||
        gst.crt "fatal: can't copy commit $1"
}

# Print the message of a commit that adds the subtree. A rejoin message has
# the trailers already.
# $1: directory of the subtree
# $2: commit of the main history
# $3: commit of the subtree
gst.__add_msg() {
    gst.__assert test $# = 3
    local dir="$1" latest_old="$2" latest_new="$3"
    local commit_message="$arg_addmerge_message"
    [[ -n "$commit_message" ]] ||
        commit_message="Add '$dir/' from commit '$latest_new'"
    [[ -z "$arg_split_rejoin" ]] || {
        printf '%s\n' "$commit_message"
        return
    }
    printf '%s\n' "$commit_message" '' "git-subtree-dir: $dir" \
        "git-subtree-mainline: $latest_old" "git-subtree-split: $latest_new"
}

# Print the message of a squashed add.
# $1: commit
# $2: directory of the subtree
gst.__add_squashed_msg() {
    gst.__assert test $# = 2
    [[ -z "$arg_addmerge_message" ]] || {
        printf '%s\n' "$arg_addmerge_message"
        return
    }
    printf '%s\n' "Merge commit '$1' as '$2'"
}

# Print the message of a rejoin.
# $1: directory of the subtree
# $2: commit of the main history
# $3: split commit
gst.__rejoin_msg() {
    gst.__assert test $# = 3
    local dir="$1" latest_old="$2" latest_new="$3"
    local commit_message="$arg_addmerge_message"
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
    local dir="$1" oldsub="$2" newsub="$3" newsub_short='' oldsub_short=''
    newsub_short=$(git rev-parse --short "$newsub")
    [[ -n "$oldsub" ]] || {
        printf '%s\n' "Squashed '$dir/' content from commit $newsub_short"
    }
    [[ -z "$oldsub" ]] || {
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

# Print the tree of a commit.
# $1: commit
gst.__toptree_for_commit() {
    gst.__assert test $# = 1
    local commit="$1"
    git rev-parse --verify "$commit^{tree}" || exit $?
}

# Print the tree of a directory in a commit, nothing if it isn't there or is
# a submodule.
# $1: commit
# $2: directory
gst.__subtree_for_commit() {
    gst.__assert test $# = 2
    local commit="$1" dir="$2" mode='' type='' tree='' name=''
    # Print the first tree, and skip submodules
    # shellcheck disable=SC2034 # read mode for the position of type
    while read mode type tree name; do
        gst.__assert test "$name" = "$dir"
        case "$type" in
        commit) continue ;;
        tree)
            printf '%s\n' "$tree"
            break
            ;;
        *)
            gst.crt "fatal: tree entry is of type $type, expected tree or" \
                "commit"
            ;;
        esac
    done < <(git ls-tree "$commit" -- "$dir") || exit $?
}

# Check whether a tree differs from that of its only parent. Count it as
# changed with more or fewer parents.
# $1: tree
# ${@:2}: parents
gst.__tree_changed() {
    gst.__assert test $# -gt 0
    local tree=$1 ptree=''
    shift
    [[ $# -eq 1 ]] || return 0
    ptree=$(gst.__toptree_for_commit "$1") || exit $?
    [[ "$ptree" != "$tree" ]]
}

# Commit a squash of the subtree at a commit, after the last squash if any,
# and print it.
# $1: last squash commit, may be empty
# $2: subtree commit of the last squash, may be empty
# $3: new subtree commit
gst.__new_squash_commit() {
    gst.__assert test $# = 3
    local old="$1" oldsub="$2" newsub="$3" tree=''
    tree=$(gst.__toptree_for_commit "$newsub") || exit $?
    # shellcheck disable=SC2086 # split the option like the original
    [[ -z "$old" ]] || {
        gst.__squash_msg "$dir" "$oldsub" "$newsub" |
            git commit-tree $arg_gpg_sign "$tree" -p "$old" || exit $?
        return
    }
    # shellcheck disable=SC2086 # split the option like the original
    gst.__squash_msg "$dir" "" "$newsub" |
        git commit-tree $arg_gpg_sign "$tree" || exit $?
}

# Print the split commit of a commit: an identical parent, unless history
# along another parent must be kept, else a copy on the new parents.
# $1: commit
# $2: tree of the subtree in it
# $3: split commits of its parents, separated by blanks
gst.__copy_or_skip() {
    gst.__assert test $# = 3
    local rev="$1" tree="$2" parent='' ptree='' identical='' nonidentical=''
    local copycommit='' mergebase='' gp='' is_new='' extras='' p=''
    # shellcheck disable=SC2206 # split the list like the original
    local -a newparent_list=($3)
    local -a gotparents=()
    gst.__assert test -n "$tree"
    for parent in "${newparent_list[@]}"; do
        ptree=$(gst.__toptree_for_commit "$parent") || exit $?
        [[ -n "$ptree" ]] || continue
        # An identical parent could be used in place of this commit. With
        # two, check whether one is an ancestor of the other, else copy.
        [[ "$ptree" != "$tree" ]] || {
            [[ -n "$identical" ]] || identical="$parent"
            [[ "$identical" == "$parent" ]] || {
                mergebase=$(git merge-base "$identical" "$parent")
                [[ "$identical" != "$mergebase" ]] || identical="$parent"
                [[ "$identical" == "$parent" || "$parent" == "$mergebase" ]] ||
                    copycommit=1
            }
        }
        [[ "$ptree" == "$tree" ]] || nonidentical="$parent"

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
    [[ -z "$identical" || -z "$nonidentical" ]] || {
        extras=$(git rev-list --count "$identical..$nonidentical")
        [[ "$extras" -eq 0 ]] || copycommit=1
    }
    [[ -z "$identical" || -n "$copycommit" ]] || {
        printf '%s\n' "$identical"
        return
    }
    gst.__copy_commit "$rev" "$tree" "$p" || exit $?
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
# $1: commit
# $2: its parents from rev-list, separated by blanks. Commits processed out
#     of order read them from the repository.
gst.__process_split_commit() {
    gst.__assert test $# = 2
    local rev="$1" parents="$2" exists='' newparents='' tree='' newrev=''
    # Count the commits that rev-list gave and those it gave too late
    [[ $indent -ne 0 ]] || revcount=$((revcount + 1))
    [[ $indent -eq 0 ]] || {
        parents=$(git rev-parse "$rev^@")
        extracount=$((extracount + 1))
    }
    gst.__progress "$revcount/$revmax ($createcount) [$extracount]"

    gst.dbg "Processing commit: $rev"
    local indent=$((indent + 1))
    exists=$(gst.__cache_get "$rev") || exit $?
    [[ -z "$exists" ]] || {
        gst.dbg "prior: $exists"
        return
    }
    createcount=$((createcount + 1))
    gst.dbg "parents: $parents"
    # shellcheck disable=SC2206 # split the list like the original
    local -a parent_list=($parents)
    gst.__check_parents "${parent_list[@]}"
    newparents=$(gst.__cache_get "${parent_list[@]}") || exit $?
    gst.dbg "newparents: $newparents"

    tree=$(gst.__subtree_for_commit "$rev" "$dir") || exit $?
    gst.dbg "tree is: $tree"
    # A commit without the subtree: is it a mainline one? Does it matter?
    [[ -n "$tree" ]] || {
        gst.__set_notree "$rev"
        [[ -z "$newparents" ]] || gst.__cache_set "$rev" "$rev"
        return
    }

    newrev=$(gst.__copy_or_skip "$rev" "$tree" "$newparents") || exit $?
    gst.dbg "newrev is: $newrev"
    gst.__cache_set "$rev" "$newrev"
    gst.__cache_set latest_new "$newrev"
    gst.__cache_set latest_old "$rev"
}

# Commands ====================================================================

# Add a commit, or a ref of a repository, as the subtree.
# $1: commit, or repository
# $2 (optional): ref of the repository
gst.add() {
    gst.__ensure_clean
    [[ $# -eq 1 || $# -eq 2 ]] || {
        gst.inf >&2 "fatal: parameters were '$*'"
        gst.crt "Provide either a commit or a repository and commit."
    }
    # Option 1: add a single commit in this repository (gst add <ref>)
    [[ $# -ne 1 ]] || {
        git rev-parse -q --verify "$1^{commit}" >/dev/null ||
            gst.crt "fatal: '$1' does not refer to a commit"
        gst.__add_commit "$@"
        return
    }
    # Option 1: add a remote repository (gst add <remote> <ref>)
    gst.__ensure_valid_ref_format "$2"
    gst.__add_repository "$@"
}

# Fetch a ref of a repository and add it as the subtree.
# $1: repository
# $2: ref
gst.__add_repository() {
    gst.__assert test $# = 2
    printf '%s\n' "git fetch $*"
    git fetch "$@" || exit $?
    gst.__add_commit FETCH_HEAD
}

# Add a commit as the subtree, merged or squashed.
# $1: commit, checked by gst.add
gst.__add_commit() {
    gst.__assert test $# = 1
    local rev='' tree='' headrev='' commit='' revp=''
    local -a headp=()
    rev=$(git rev-parse --verify "$1^{commit}") || exit $?

    gst.dbg "Adding $dir as '$rev'..."
    # Read the tree only for a genuine add, not the one of a rejoin
    [[ -n "$arg_split_rejoin" ]] ||
        git read-tree --prefix="$dir" "$rev" || exit $?
    git checkout -- "$dir" || exit $?
    tree=$(git write-tree) || exit $?

    # Merge with HEAD, unless it is the commit itself
    headrev=$(git rev-parse --verify HEAD) || exit $?
    [[ -z "$headrev" || "$headrev" == "$rev" ]] || headp=(-p "$headrev")

    # Commit a squash of the subtree as the second parent, or the commit

    # shellcheck disable=SC2086 # split the option like the original
    [[ -z "$arg_addmerge_squash" ]] || {
        rev=$(gst.__new_squash_commit "" "" "$rev") || exit $?
        commit=$(gst.__add_squashed_msg "$rev" "$dir" |
            git commit-tree $arg_gpg_sign "$tree" "${headp[@]}" \
                -p "$rev") || exit $?
    }
    # shellcheck disable=SC2086 # split the option like the original
    [[ -n "$arg_addmerge_squash" ]] || {
        revp=$(peel_committish "$rev") || exit $?
        commit=$(gst.__add_msg "$dir" "$headrev" "$rev" |
            git commit-tree $arg_gpg_sign "$tree" "${headp[@]}" \
                -p "$revp") || exit $?
    }
    git reset "$commit" || exit $?
    gst.inf >&2 "Added dir '$dir'"
}

# Split the history of the subtree, and print its last commit.
# $1 (optional): commit to split, HEAD by default
# $2 (optional): repository to fetch split commits from
gst.split() {
    local rev='' repository='' unrevs='' latest_new='' latest_old=''
    local action='' commit='' parents='' squash='' onto_rev=''
    local -a excludes=()
    [[ $# -le 2 ]] || gst.crt "fatal: you must provide exactly one revision," \
        "and optionally a repository.  Got: '$*'"
    [[ $# -ne 0 ]] || rev=$(git rev-parse HEAD)
    [[ $# -eq 0 ]] || rev=$(git rev-parse -q --verify "$1^{commit}") ||
        gst.crt "fatal: '$1' does not refer to a commit"
    # Check the prefix against the commit, not the working tree
    git cat-file -e "$rev:$dir" 2>/dev/null ||
        gst.crt "fatal: '$dir' does not exist; use 'git subtree add'"
    [[ $# -ne 2 ]] || repository="$2"
    [[ -z "$arg_split_rejoin" ]] || gst.__ensure_clean

    gst.dbg "Splitting $dir..."
    gst.__cache_setup || exit $?
    # The history of --onto is the subtree already: map its commits to
    # themselves
    [[ -z "$arg_split_onto" ]] || {
        gst.dbg "Reading history for --onto=$arg_split_onto..."
        # shellcheck disable=SC2086 # split the option like the original
        while read onto_rev; do
            gst.dbg "cache: $onto_rev"
            gst.__cache_set "$onto_rev" "$onto_rev"
        done < <(git rev-list $arg_split_onto) || exit $?
    }
    unrevs="$(gst.__find_existing_splits "$dir" "$rev" "$repository")" ||
        exit $?
    [[ -z "$unrevs" ]] || mapfile -t excludes <<<"$unrevs"

    # Don't restrict rev-list to the directory: some parents have the
    # subtree at their root, which wouldn't match
    local revmax='' revcount=0 createcount=0 extracount=0
    revmax=$(git rev-list --topo-order --reverse --parents "$rev" \
        "${excludes[@]}" | wc -l)
    # Split the commits, parents first, as far as rev-list knows them
    while read commit parents; do
        gst.__process_split_commit "$commit" "$parents"
    done < <(git rev-list --topo-order --reverse --parents "$rev" \
        "${excludes[@]}") || exit $?

    latest_new=$(gst.__cache_get latest_new) || exit $?
    [[ -n "$latest_new" ]] || gst.crt "fatal: no new revisions were found"

    # Merge the split history back, as an add the first time
    [[ -z "$arg_split_rejoin" ]] || {
        gst.dbg "Merging split branch into HEAD..."
        latest_old=$(gst.__cache_get latest_old) || exit $?
        arg_addmerge_message="$(gst.__rejoin_msg "$dir" "$latest_old" \
            "$latest_new")" || exit $?
        squash="$(gst.__find_latest_squash "$dir")"
        [[ -n "$squash" ]] || gst.add "$latest_new" >&2 || exit $?
        [[ -z "$squash" ]] || gst.merge "$latest_new" >&2 || exit $?
    }
    [[ -z "$arg_split_branch" ]] || {
        action='Created'
        ! gst.__rev_exists "refs/heads/$arg_split_branch" || {
            git merge-base --is-ancestor "$arg_split_branch" \
                "$latest_new" ||
                gst.crt "fatal: branch '$arg_split_branch' is not an" \
                    "ancestor of commit '$latest_new'."
            action='Updated'
        }
        git update-ref -m 'subtree split' \
            "refs/heads/$arg_split_branch" "$latest_new" || exit $?
        gst.inf >&2 "$action branch '$arg_split_branch'"
    }
    printf '%s\n' "$latest_new"
    exit 0
}

# Merge a commit into the subtree, squashed if asked to.
# $1: commit
# $2 (optional): repository to fetch split commits from
gst.merge() {
    local rev='' repository='' first_split='' old='' sub='' new=''
    [[ $# -ge 1 && $# -le 2 ]] || gst.crt "fatal: you must provide exactly" \
        "one revision, and optionally a repository. Got: '$*'"
    rev=$(git rev-parse -q --verify "$1^{commit}") ||
        gst.crt "fatal: '$1' does not refer to a commit"
    [[ $# -ne 2 ]] || repository="$2"
    gst.__ensure_clean

    [[ -z "$arg_addmerge_squash" ]] || {
        first_split="$(gst.__find_latest_squash "$dir" "$repository")" ||
            exit $?
        [[ -n "$first_split" ]] ||
            gst.crt "fatal: can't squash-merge: '$dir' was never added."
        read old sub <<<"$first_split"
        [[ "$sub" != "$rev" ]] || {
            gst.inf >&2 "Subtree is already at commit $rev."
            exit 0
        }
        new=$(gst.__new_squash_commit "$old" "$sub" "$rev") || exit $?
        gst.dbg "New squash commit: $new"
        rev="$new"
    }

    # shellcheck disable=SC2086 # split the option like the original
    [[ -z "$arg_addmerge_message" ]] || {
        git merge --no-ff -Xsubtree="$arg_prefix" \
            --message="$arg_addmerge_message" $arg_gpg_sign "$rev"
        return
    }
    # shellcheck disable=SC2086 # split the option like the original
    git merge --no-ff -Xsubtree="$arg_prefix" $arg_gpg_sign "$rev"
}

# Fetch a ref of a repository and merge it into the subtree.
# $1: repository
# $2: ref
gst.pull() {
    [[ $# -eq 2 ]] || gst.crt "fatal: you must provide <repository> <ref>"
    local repository="$1" ref="$2"
    gst.__ensure_clean
    gst.__ensure_valid_ref_format "$ref"
    git fetch "$repository" "$ref" || exit $?
    gst.merge FETCH_HEAD "$repository"
}

# Split the subtree of a commit and push it to a branch of a repository.
# $1: repository
# $2: refspec, as [+][<commit>:]<branch>, the commit HEAD by default
gst.push() {
    [[ $# -eq 2 ]] ||
        gst.crt "fatal: you must provide <repository> <refspec>"
    [[ -e "$dir" ]] ||
        gst.crt "fatal: '$dir' must already exist. Try 'git subtree add'."
    local repository="$1" refspec="${2#+}" remoteref=''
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
    localrev=$(gst.split "$localrev_presplit" "$repository") || gst.crt
    git push "$repository" "$localrev":"refs/heads/$remoteref"
}

gst.main "$@"
